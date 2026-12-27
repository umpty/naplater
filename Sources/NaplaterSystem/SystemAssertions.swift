package import Foundation
import IOKit.pwr_mgt
package import NaplaterCore

/// The power assertions of macOS.
@MainActor
package final class SystemAssertions: Assertions {
  package init() {}

  package func hold(
    _ kind: Assertion.Kind, name: String, limit: TimeInterval?
  ) throws(AssertionRefused) -> UInt32 {
    var id = IOPMAssertionID(kIOPMNullAssertionID)
    // SAFETY: the strings live until the call returns, and the number is written by it.
    let result = unsafe IOPMAssertionCreateWithDescription(
      kind.rawValue as CFString, name as CFString, nil, nil, nil, limit ?? 0,
      limit == nil ? nil : kIOPMAssertionTimeoutActionRelease as CFString, &id)
    guard result == kIOReturnSuccess else { throw AssertionRefused(code: result) }
    return id
  }

  package func release(_ id: UInt32) { IOPMAssertionRelease(id) }

  package func list() -> [Assertion]? {
    var answer: Unmanaged<CFDictionary>?
    // SAFETY: the call hands over one reference to the dictionary, which is taken here.
    guard unsafe IOPMCopyAssertionsByProcess(&answer) == kIOReturnSuccess else { return nil }
    guard let answer = unsafe answer?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
      return drivers() + setting()
    }
    return answer.flatMap { process, entries in
      entries.compactMap { Assertion(process: process.int32Value, entry: $0) }
    } + drivers() + setting()
  }

  /// `pmset disablesleep` prevents all sleep for everybody, and is in no list.
  private func setting() -> [Assertion] {
    guard RootDomain.property("SleepDisabled") as? Bool == true else { return [] }
    var assertion = Assertion(id: 0, process: 0, type: Assertion.Kind.system.rawValue, name: "")
    assertion.processName = Assertion.sleepSetting
    return [assertion]
  }

  /// What the drivers in the kernel hold, which is in a list of its own.
  private func drivers() -> [Assertion] {
    // SAFETY: the name ends with a zero, and the description of the service is used up by the call.
    let root = unsafe IOServiceGetMatchingService(
      kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    guard root != IO_OBJECT_NULL else { return [] }
    defer { IOObjectRelease(root) }
    // SAFETY: the call hands over one reference to the list, which is taken here.
    let entries = unsafe IORegistryEntryCreateCFProperty(
      root, "DriverPMAssertionsDetailed" as CFString, nil, 0)?.takeRetainedValue()
    return (entries as? [[String: Any]] ?? []).compactMap(Assertion.init(driver:))
  }
}

extension Assertion {
  private enum Key {
    static let id = "AssertionId"
    static let started = "AssertStartWhen"
    static let timeLeft = "AssertTimeoutTimeLeft"
    static let client = "AssertionOnBehalfOfPID"
    static let process = "Process Name"
    static let resources = "ResourcesUsed"
  }

  private enum DriverKey {
    static let id = "ID"
    static let level = "Level"
    static let kinds = "Assertions"
    static let owner = "Owner"
    static let system = 0x01
    static let display = 0x20
  }

  /// Nothing when it is switched off, or concerns neither the Mac nor its display.
  package init?(driver entry: [String: Any]) {
    guard let id = (entry[DriverKey.id] as? NSNumber)?.uint32Value,
      let level = (entry[DriverKey.level] as? NSNumber)?.intValue, level != 0,
      let kinds = (entry[DriverKey.kinds] as? NSNumber)?.intValue,
      kinds & (DriverKey.system | DriverKey.display) != 0
    else { return nil }
    let kind: Kind = kinds & DriverKey.display != 0 ? .display : .system
    self.init(
      id: id, process: 0, type: kind.rawValue, name: entry[DriverKey.owner] as? String ?? "")
    processName = "kernel"
  }

  /// Nothing when the entry is switched off, or is not what this version knows.
  package init?(process: Int32, entry: [String: Any]) {
    guard let id = (entry[Key.id] as? NSNumber)?.uint32Value,
      let type = entry[kIOPMAssertionTypeKey] as? String,
      (entry[kIOPMAssertionLevelKey] as? NSNumber)?.intValue != Int(kIOPMAssertionLevelOff)
    else { return nil }
    self.init(
      id: id, process: process, type: type,
      name: entry[kIOPMAssertionNameKey] as? String ?? "",
      started: entry[Key.started] as? Date,
      timeLeft: (entry[Key.timeLeft] as? NSNumber)?.doubleValue)
    client = (entry[Key.client] as? NSNumber)?.int32Value
    processName = entry[Key.process] as? String ?? ""
    details = entry[kIOPMAssertionDetailsKey] as? String ?? ""
    reason = entry[kIOPMAssertionHumanReadableReasonKey] as? String ?? ""
    resources = entry[Key.resources] as? [String] ?? []
  }
}
