package import Foundation

/// One entry of the list that macOS keeps of everything that prevents sleep.
package struct Assertion: Sendable, Equatable {
  package enum Kind: String, Sendable, CaseIterable {
    case system = "PreventUserIdleSystemSleep"
    case display = "PreventUserIdleDisplaySleep"
  }

  /// Stands for the setting that prevents all sleep, which no process holds.
  package static let sleepSetting = "SleepDisabled"

  package let id: UInt32
  package let process: Int32
  package let type: String
  package let name: String
  /// The program that it is held for, when that is another one.
  package var client: Int32?
  package var processName = ""
  package var details = ""
  /// Written for people by the program that holds it.
  package var reason = ""
  package var resources: [String] = []
  package let started: Date?
  /// Seconds until macOS ends it by itself.
  package let timeLeft: TimeInterval?

  package init(
    id: UInt32, process: Int32, type: String, name: String, started: Date? = nil,
    timeLeft: TimeInterval? = nil
  ) {
    self.id = id
    self.process = process
    self.type = type
    self.name = name
    self.started = started
    self.timeLeft = timeLeft
  }
}

package struct AssertionRefused: Error, Equatable {
  package let code: Int32
  package init(code: Int32) { self.code = code }
}

/// The only way to keep the Mac awake, and to see what does.
@MainActor
package protocol Assertions: AnyObject {
  /// Asks macOS to prevent one kind of sleep. macOS ends it after `limit` seconds, also when this program hangs.
  func hold(_ kind: Assertion.Kind, name: String, limit: TimeInterval?) throws(AssertionRefused)
    -> UInt32
  func release(_ id: UInt32)
  /// Everything that macOS lists at this moment, or nothing when it does not answer.
  func list() -> [Assertion]?
}
