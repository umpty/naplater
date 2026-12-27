import Foundation
import NaplaterCore

/// Keeps a list the way macOS does, and ends what has a limit when the time is there.
@MainActor
final class FakeAssertions: Assertions {
  var refuses: Set<Assertion.Kind> = []
  var answers = true
  /// Leaves an entry in the list although it was let go of.
  var keepsReleased = false
  private(set) var least = Int.max
  private(set) var entries: [UInt32: (assertion: Assertion, limit: TimeInterval?)] = [:]
  private var last: UInt32 = 0

  func hold(_ kind: Assertion.Kind, name: String, limit: TimeInterval?) throws(AssertionRefused)
    -> UInt32
  {
    if refuses.contains(kind) { throw AssertionRefused(code: -1) }
    last += 1
    entries[last] = (Assertion(id: last, process: 1, type: kind.rawValue, name: name), limit)
    return last
  }

  func release(_ id: UInt32) {
    if !keepsReleased { entries[id] = nil }
    least = min(least, entries.count)
  }

  func list() -> [Assertion]? { answers ? entries.values.map(\.assertion) : nil }

  func forgetAll() { entries = [:] }
  var kinds: Set<String> { Set(entries.values.map(\.assertion.type)) }
  var limits: Set<TimeInterval?> { Set(entries.values.map(\.limit)) }
}

/// A clock that goes on when it is told to.
@MainActor
final class FakeClock: Clock {
  private(set) var now = Moment(date: Date(timeIntervalSince1970: 1_800_000_000), uptime: 1000)
  private var planned: (at: TimeInterval, action: @MainActor () -> Void)?
  var plannedIn: TimeInterval? { planned.map { $0.at - now.uptime } }

  func call(after delay: TimeInterval?, _ action: @escaping @MainActor () -> Void) {
    planned = delay.map { (now.uptime + $0, action) }
  }

  func pass(_ seconds: TimeInterval) {
    now.date += seconds
    now.uptime += seconds
    if let planned, planned.at <= now.uptime {
      self.planned = nil
      planned.action()
    }
  }

  /// Somebody sets the clock on the wall.
  func set(ahead seconds: TimeInterval) { now.date += seconds }
}

@MainActor
final class FakeStorage: PreferencesStorage {
  var values: [String: Any] = [:]
  func object(forKey key: String) -> Any? { values[key] }
  func set(_ value: Any?, forKey key: String) { values[key] = value }
}
