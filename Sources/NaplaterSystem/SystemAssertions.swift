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
      return []
    }
    return answer.flatMap { process, entries in
      entries.compactMap { Assertion(process: process.int32Value, entry: $0) }
    }
  }
}

extension Assertion {
  private enum Key {
    static let id = "AssertionId"
    static let started = "AssertStartWhen"
    static let timeLeft = "AssertTimeoutTimeLeft"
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
  }
}
