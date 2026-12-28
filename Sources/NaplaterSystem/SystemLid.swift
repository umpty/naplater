import AppKit
import CoreGraphics
package import Foundation
import IOKit
import IOKit.graphics
import IOKit.pwr_mgt
package import LocalAuthentication
package import NaplaterCore
import OSLog

/// The real lid. Everything here needs no rights, and the kernel forgets it at a restart.
@MainActor
package final class SystemLid: LidMachine {
  private static let log = Logger(subsystem: "io.github.umpty.naplater", category: "lid")
  /// `kIOPMMessageClamshellStateChange`, which is a macro that Swift does not see.
  private static let lidChanged: UInt32 = 0xe003_4100
  private static let mostDisplays = 16

  package var changed: () -> Void = {}
  package var fellAsleep: () -> Void = {}
  private let around = SystemSurroundings()
  private var isHeld = false
  private var notification: io_object_t = IO_OBJECT_NULL
  private var observers: [Task<Void, Never>] = []

  package init() {
    around.changed = { [weak self] in self?.changed() }
    // The state is only told after somebody asked for it once.
    _ = ProcessInfo.processInfo.thermalState
    let centers: [(NotificationCenter, Notification.Name)] = [
      (.default, ProcessInfo.thermalStateDidChangeNotification),
      (NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
      (NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidWakeNotification),
      (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")),
      (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsUnlocked")),
    ]
    observers = centers.map { center, name in
      Task { [weak self] in
        for await _ in center.notifications(named: name).map({ _ in 0 }) { self?.changed() }
      }
    }
    listenToLid()
    listenToDisplays()
  }

  package var facts: LidFacts {
    var facts = LidFacts()
    facts.isClosed = RootDomain.isLidClosed ?? false
    facts.hasOutsideDisplay = Self.hasOutsideDisplay
    // Read now, because what was told last may be old by the time it matters.
    facts.power = SystemSurroundings.readPower()
    facts.isHot = [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
    facts.isLocked = Self.isLocked
    // Only asked when it counts.
    if facts.isAlone { facts.protection = Self.protection }
    facts.unused = Self.unused
    return facts
  }

  package func hold(_ isOn: Bool) -> Bool {
    let result = Self.ask(isOn)
    let isDone = result == kIOReturnSuccess
    if isOn != isHeld || !isDone {
      Self.log.notice("\(isOn ? "hold" : "let go", privacy: .public): \(result, privacy: .public)")
    }
    if isDone { isHeld = isOn }
    return isDone
  }

  /// Without a guard. The kernel does not say whether somebody holds the lid, so nobody can look first.
  package static func letGo() {
    let result = ask(false)
    if result != kIOReturnSuccess { log.error("let go: \(result, privacy: .public)") }
  }

  private static func ask(_ isOn: Bool) -> IOReturn {
    RootDomain.call { connection in
      var input: [UInt64] = [isOn ? 1 : 0]
      // SAFETY: the call reads the one number that it is told of, and gives nothing back.
      return unsafe IOConnectCallScalarMethod(
        connection, UInt32(kPMSetClamshellSleepState), &input, 1, nil, nil)
    }
  }

  package func turnDisplayOff() {
    // It turns off every display, so never with another one, whatever asked for it.
    guard !Self.hasOutsideDisplay else { return }
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/pmset")
    process.arguments = ["displaysleepnow"]
    do { try process.run() } catch { Self.log.error("display: \(error)") }
  }

  package func sleep() {
    let result = RootDomain.call { IOPMSleepSystem($0) }
    Self.log.notice("sleep: \(result, privacy: .public)")
  }

  private static var isLocked: Bool {
    isLocked(CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:], at: Date())
  }

  /// macOS calls a Mac locked as soon as its display is off, also when it will not ask for the password. The time beside
  /// it is when the password counts, which lies far ahead when that is never.
  package static func isLocked(_ session: [String: Any], at now: Date) -> Bool {
    guard (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true,
      let start = (session["CGSSessionScreenLockedTime"] as? NSNumber)?.doubleValue
    else { return false }
    return start <= now.timeIntervalSince1970 + 1
  }

  /// Asks what macOS would ask for, and tries nothing, so no login can fail.
  package static var protection: Protection {
    protection(
      password: refusal(.deviceOwnerAuthentication),
      watch: refusal(.deviceOwnerAuthenticationWithCompanion))
  }

  /// Both are why macOS could not ask for it, and nothing when it could.
  package static func protection(password: LAError.Code?, watch: LAError.Code?) -> Protection {
    switch password {
    case .passcodeNotSet: .none
    case nil: watch == nil ? .watch : .password
    default: .unknown
    }
  }

  private static func refusal(_ policy: LAPolicy) -> LAError.Code? {
    var problem: NSError?
    if unsafe LAContext().canEvaluatePolicy(policy, error: &problem) { return nil }
    return (problem as? LAError)?.code ?? .invalidContext
  }

  /// Screen Sharing posts what it gets as events too.
  private static var unused: TimeInterval {
    CGEventType(rawValue: ~0).map {
      CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
    } ?? .infinity
  }

  private static var hasOutsideDisplay: Bool {
    var displays = [CGDirectDisplayID](repeating: 0, count: mostDisplays)
    var count: UInt32 = 0
    // SAFETY: the list has room for as many displays as the call is told.
    guard unsafe CGGetOnlineDisplayList(UInt32(mostDisplays), &displays, &count) == .success else {
      return false
    }
    // Without any display macOS makes one up, which has no maker. Taken for a real one, a Mac in a bag would count as
    // one on a desk.
    return displays.prefix(Int(count)).contains { display in
      let maker = CGDisplayVendorNumber(display)
      return CGDisplayIsBuiltin(display) == 0
        && ![0, UInt32(kDisplayVendorIDUnknown), .max].contains(maker)
    }
  }

  private func listenToLid() {
    let service = RootDomain.service
    guard service != IO_OBJECT_NULL, let port = unsafe IONotificationPortCreate(kIOMainPortDefault)
    else { return }
    defer { IOObjectRelease(service) }
    // The port is needed until the process ends, so nobody destroys it.
    unsafe IONotificationPortSetDispatchQueue(port, .main)
    // SAFETY: this object lives as long as the guard, so the unretained pointer stays valid.
    let myself = unsafe Unmanaged.passUnretained(self).toOpaque()
    unsafe IOServiceAddInterestNotification(
      port, service, kIOGeneralInterest,
      { context, _, message, argument in
        guard message == SystemLid.lidChanged else { return }
        let address = UInt(bitPattern: context)
        let bits = UInt(bitPattern: argument)
        MainActor.assumeIsolated {
          guard let pointer = unsafe UnsafeRawPointer(bitPattern: address) else { return }
          let lid = unsafe Unmanaged<SystemLid>.fromOpaque(pointer).takeUnretainedValue()
          lid.lidMoved(isClosed: bits & 1 != 0, causesSleep: bits & 2 != 0)
        }
      }, myself, &notification)
  }

  private func lidMoved(isClosed: Bool, causesSleep: Bool) {
    Self.log.notice(
      "lid \(isClosed ? "closed" : "open", privacy: .public), sleeps \(causesSleep, privacy: .public)"
    )
    if isHeld, isClosed, causesSleep { fellAsleep() }
    changed()
  }

  private func listenToDisplays() {
    // SAFETY: as above.
    let myself = unsafe Unmanaged.passUnretained(self).toOpaque()
    unsafe CGDisplayRegisterReconfigurationCallback(
      { _, flags, context in
        guard !flags.contains(.beginConfigurationFlag) else { return }
        let address = UInt(bitPattern: context)
        MainActor.assumeIsolated {
          guard let pointer = unsafe UnsafeRawPointer(bitPattern: address) else { return }
          unsafe Unmanaged<SystemLid>.fromOpaque(pointer).takeUnretainedValue().changed()
        }
      }, myself)
  }
}
