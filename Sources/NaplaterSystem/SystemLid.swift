import AppKit
import CoreGraphics
import IOKit
import IOKit.graphics
import IOKit.pwr_mgt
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
      (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")),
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
    facts.power = around.power
    facts.isHot = [.serious, .critical].contains(ProcessInfo.processInfo.thermalState)
    facts.isLocked = Self.isLocked
    return facts
  }

  package func hold(_ isOn: Bool) -> Bool {
    let result = RootDomain.call { connection in
      var input: [UInt64] = [isOn ? 1 : 0]
      // SAFETY: the call reads the one number that it is told of, and gives nothing back.
      return unsafe IOConnectCallScalarMethod(
        connection, UInt32(kPMSetClamshellSleepState), &input, 1, nil, nil)
    }
    let isDone = result == kIOReturnSuccess
    if isOn != isHeld || !isDone {
      Self.log.notice("\(isOn ? "hold" : "let go", privacy: .public): \(result, privacy: .public)")
    }
    if isDone { isHeld = isOn }
    return isDone
  }

  /// There is no public call for it. When this one is gone the Mac stays unlocked, which is seen and ends everything.
  package func lock() {
    typealias Lock = @convention(c) () -> Int32
    let path = "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login"
    guard let library = unsafe dlopen(path, RTLD_LAZY),
      let address = unsafe dlsym(library, "SACLockScreenImmediate")
    else { return Self.log.error("no call that locks") }
    // SAFETY: the function takes nothing and returns a number, as every known version of it does.
    let result = unsafe unsafeBitCast(address, to: Lock.self)()
    Self.log.notice("lock: \(result, privacy: .public)")
  }

  package func turnDisplayOff() {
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
    let session = CGSessionCopyCurrentDictionary() as? [String: Any]
    return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
  }

  private static var hasOutsideDisplay: Bool {
    var displays = [CGDirectDisplayID](repeating: 0, count: mostDisplays)
    var count: UInt32 = 0
    // SAFETY: the list has room for as many displays as the call is told.
    guard unsafe CGGetOnlineDisplayList(UInt32(mostDisplays), &displays, &count) == .success else {
      return false
    }
    // Without any display macOS makes one up, which has no maker and no size. Taken for a real one, a Mac in a bag would
    // count as one on a desk.
    return displays.prefix(Int(count)).contains { display in
      let maker = CGDisplayVendorNumber(display)
      return CGDisplayIsBuiltin(display) == 0 && maker != 0
        && maker != UInt32(kDisplayVendorIDUnknown)
        && maker != .max && CGDisplayScreenSize(display).width > 0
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
