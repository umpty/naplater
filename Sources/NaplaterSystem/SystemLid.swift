import AppKit
import CoreGraphics
package import Foundation
import IOKit
import IOKit.graphics
import IOKit.pwr_mgt
import LocalAuthentication
package import NaplaterCore
import OSLog
import OpenDirectory
import Synchronization

/// The real lid. Everything here needs no rights, and the kernel forgets it at a restart.
@MainActor
package final class SystemLid: LidMachine {
  private static let log = Logger(subsystem: "io.github.umpty.naplater", category: "lid")
  /// `kIOPMMessageClamshellStateChange`, which is a macro that Swift does not see.
  private static let lidChanged: UInt32 = 0xe003_4100
  private static let mostDisplays = 16
  /// Asking takes a process, and what it says changes rarely.
  private static let protectionInterval = Duration.seconds(30)

  package var changed: () -> Void = {}
  package var fellAsleep: () -> Void = {}
  private let around = SystemSurroundings()
  private var isHeld = false
  private var protection: (value: Protection, moment: ContinuousClock.Instant)?
  private var memory = ProtectionMemory()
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
    // Only asked when it counts, and once before that, so that a slow answer later has an older one to fall back on.
    if facts.isAlone {
      facts.protection = knownProtection()
    } else {
      protection = nil
      if !memory.isKnown { _ = memory.hear(Self.measuredProtection) }
    }
    facts.unused = Self.unused
    return facts
  }

  private func knownProtection() -> Protection {
    let now = ContinuousClock.now
    if let protection, now - protection.moment < Self.protectionInterval { return protection.value }
    let answer = Self.measuredProtection
    let value = memory.hear(answer)
    // One that did not come is asked again at the next look.
    protection = answer.map { _ in (value, now) }
    return value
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

  /// No password is tried, because each try that fails leaves a line about a failed login. Whether there is one is only
  /// known from FileVault, which takes no account without a password.
  package nonisolated static var protection: Protection { measuredProtection ?? .unknown }

  /// Nothing when one of the questions was not answered in time.
  package nonisolated static var measuredProtection: Protection? {
    guard let watch = bounded(within: questionLimit, { canWatchUnlock }) else { return nil }
    if watch { return .watch }
    guard let authorities = bounded(within: questionLimit, { authorities }),
      let isEncrypted = isEncrypted(asking: fdesetup)
    else { return nil }
    return protection(authorities: authorities, isEncrypted: isEncrypted)
  }

  private nonisolated static let questionLimit: TimeInterval = 2

  /// What `work` gives, or nothing when it takes longer than `limit`. It goes on in a thread of its own, which is left
  /// behind.
  package nonisolated static func bounded<T: Sendable>(
    within limit: TimeInterval, _ work: @escaping @Sendable () -> T
  ) -> T? {
    let answer = Mutex<T?>(nil)
    let done = DispatchSemaphore(value: 0)
    Thread {
      let value = work()
      answer.withLock { $0 = value }
      done.signal()
    }.start()
    guard done.wait(timeout: .now() + limit) == .success else { return nil }
    return answer.withLock { $0 }
  }

  /// `authorities` say how macOS checks the password of the account. Nothing when they cannot be read, and empty when
  /// there is no password.
  package nonisolated static func protection(authorities: [String]?, isEncrypted: Bool)
    -> Protection
  {
    guard let authorities else { return .unknown }
    if authorities.isEmpty { return .none }
    let isUnlockingTheDisk = authorities.contains { $0.contains(";SecureToken;") }
    return isEncrypted && isUnlockingTheDisk ? .password : .unknown
  }

  private nonisolated static var canWatchUnlock: Bool {
    unsafe LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithCompanion, error: nil)
  }

  private nonisolated static var authorities: [String]? {
    // SAFETY: each call hands over one reference, which is taken here, and nobody asks for the error.
    guard
      let node = unsafe ODNodeCreateWithNodeType(
        nil, nil, ODNodeType(kODNodeTypeLocalNodes), nil)?.takeRetainedValue(),
      let account = unsafe ODNodeCopyRecord(
        node, kODRecordTypeUsers, NSUserName() as CFString, nil, nil)?
        .takeRetainedValue()
    else { return nil }
    let values = unsafe ODRecordCopyValues(
      account, kODAttributeTypeAuthenticationAuthority, nil)?.takeRetainedValue()
    return values as? [String] ?? []
  }

  private nonisolated static let fdesetup = URL(filePath: "/usr/bin/fdesetup")
  /// A guard that waits for it for ever would look at nothing else.
  private nonisolated static let fdesetupLimit: TimeInterval = 3

  /// Its words say enough. Waiting for its end would let the run loop go on.
  package nonisolated static func isEncrypted(
    asking program: URL, within limit: TimeInterval = fdesetupLimit
  ) -> Bool? {
    let process = Process()
    process.executableURL = program
    process.arguments = ["isactive"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return false }
    defer { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
    let words = Mutex(Data())
    let done = DispatchSemaphore(value: 0)
    let reader = pipe.fileHandleForReading
    Thread {
      let data = (try? reader.readToEnd()) ?? Data()
      words.withLock { $0 = data }
      done.signal()
    }.start()
    guard done.wait(timeout: .now() + limit) == .success else {
      return nil
    }
    return String(decoding: words.withLock { $0 }, as: UTF8.self).hasPrefix("true")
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
    // One that macOS or a program makes up is in the list too, with any maker. Taken for a real one, a Mac in a bag would
    // count as one on a desk.
    let outside = displays.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }
    if outside.isEmpty { return false }
    let connected = connectedDisplays()
    return outside.contains {
      connected.contains(
        ConnectedDisplay(maker: CGDisplayVendorNumber($0), model: CGDisplayModelNumber($0)))
    }
  }

  package struct ConnectedDisplay: Hashable {
    package let maker: UInt32
    package let model: UInt32

    package init(maker: UInt32, model: UInt32) {
      self.maker = maker
      self.model = model
    }

    /// As a driver describes it, on Apple silicon and on Intel.
    package init?(_ properties: [String: Any]) {
      let product = (properties["DisplayAttributes"] as? [String: Any])?["ProductAttributes"]
      let values = product as? [String: Any] ?? properties
      guard
        let maker = (values["LegacyManufacturerID"] ?? values[kDisplayVendorID]) as? NSNumber,
        let model = (values["ProductID"] ?? values[kDisplayProductID]) as? NSNumber
      else { return nil }
      self.init(maker: maker.uint32Value, model: model.uint32Value)
    }
  }

  /// What the drivers of the displays found at the other end of a cable.
  package static func connectedDisplays() -> Set<ConnectedDisplay> {
    var found: Set<ConnectedDisplay> = []
    for name in ["IOMobileFramebuffer", "IODisplayConnect"] {
      var iterator: io_iterator_t = IO_OBJECT_NULL
      // SAFETY: the name ends with a zero, the description is used up by the call, and the iterator is written by it.
      guard
        unsafe IOServiceGetMatchingServices(
          kIOMainPortDefault, IOServiceMatching(name), &iterator) == kIOReturnSuccess
      else { continue }
      defer { IOObjectRelease(iterator) }
      while case let service = IOIteratorNext(iterator), service != IO_OBJECT_NULL {
        defer { IOObjectRelease(service) }
        if let display = ConnectedDisplay(properties(of: service)) { found.insert(display) }
      }
    }
    return found
  }

  private static func properties(of service: io_service_t) -> [String: Any] {
    // The one in the lid has no maker here either way, and is left out before.
    if let attributes = unsafe IORegistryEntryCreateCFProperty(
      service, "DisplayAttributes" as CFString, nil, 0)?.takeRetainedValue()
    {
      return ["DisplayAttributes": attributes]
    }
    // SAFETY: both calls hand over one reference, which is taken here.
    let information = unsafe IODisplayCreateInfoDictionary(
      service, IOOptionBits(kIODisplayOnlyPreferredName))?.takeRetainedValue()
    return information as? [String: Any] ?? [:]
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
