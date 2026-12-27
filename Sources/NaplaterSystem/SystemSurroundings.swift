import AppKit
import IOKit.ps
package import NaplaterCore

/// The battery and the programs of this Mac. Listens to changes and never asks by itself.
@MainActor
package final class SystemSurroundings: Surroundings {
  package var changed: () -> Void = {}
  package private(set) var power: Power?
  package private(set) var running: Set<String> = []
  private var programs: NSKeyValueObservation?
  private var process: (any DispatchSourceProcess)?

  package init() {
    power = Self.readPower()
    listenToPower()
    programs = NSWorkspace.shared.observe(\.runningApplications, options: .initial) {
      [weak self] _, _ in
      MainActor.assumeIsolated { self?.readPrograms() }
    }
  }

  private func readPrograms() {
    let now = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    guard now != running else { return }
    running = now
    changed()
  }

  fileprivate func powerChanged() {
    let now = Self.readPower()
    guard now != power else { return }
    power = now
    changed()
  }

  private static func readPower() -> Power? {
    // SAFETY: both calls hand over a reference, which is taken here.
    guard let blob = unsafe IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let sources = unsafe IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
    else { return nil }
    let descriptions = sources.compactMap {
      // SAFETY: the description belongs to `blob`, which outlives the copy made here.
      unsafe IOPSGetPowerSourceDescription(blob, $0)?.takeUnretainedValue() as? [String: Any]
    }
    return descriptions.compactMap(Power.init(description:)).first
  }

  private func listenToPower() {
    // SAFETY: this object lives as long as the application, so the unretained pointer stays valid.
    let myself = unsafe Unmanaged.passUnretained(self).toOpaque()
    let source = unsafe IOPSNotificationCreateRunLoopSource(
      { context in
        let address = UInt(bitPattern: context)
        MainActor.assumeIsolated {
          guard let pointer = unsafe UnsafeRawPointer(bitPattern: address) else { return }
          unsafe Unmanaged<SystemSurroundings>.fromOpaque(pointer).takeUnretainedValue()
            .powerChanged()
        }
      }, myself)
    guard let source = unsafe source?.takeRetainedValue() else { return }
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
  }

  package func watch(_ process: Int32?, ended: @escaping @MainActor () -> Void) {
    self.process?.cancel()
    self.process = nil
    guard let process else { return }
    let source = DispatchSource.makeProcessSource(
      identifier: process, eventMask: .exit, queue: .main)
    let end = { @MainActor [weak self, weak source] in
      guard let self, let source, self.process === source else { return }
      source.cancel()
      self.process = nil
      ended()
    }
    source.setEventHandler { MainActor.assumeIsolated(end) }
    self.process = source
    source.resume()
    if !Self.exists(process) { end() }
  }

  package static func exists(_ process: Int32) -> Bool {
    process > 0 && (kill(process, 0) == 0 || errno == EPERM)
  }
}

extension Power {
  /// Nothing for anything but the battery inside of the Mac.
  package init?(description: [String: Any]) {
    guard description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
      description[kIOPSIsPresentKey] as? Bool != false,
      let level = description[kIOPSCurrentCapacityKey] as? Int,
      let most = description[kIOPSMaxCapacityKey] as? Int, most > 0, level >= 0
    else { return nil }
    self.init(
      isOnBattery: description[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue,
      level: Int((100 * Double(min(level, most)) / Double(most)).rounded()))
  }
}
