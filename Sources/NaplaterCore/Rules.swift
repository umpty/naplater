import Foundation

/// Decides between the user, the triggers and the battery. What the user did last wins.
package struct Rules: Sendable {
  package struct Facts: Sendable {
    package let now: Moment
    package let active: [Triggers.Active]
    /// The battery is in use, and below the limit.
    package let isLow: Bool

    package init(now: Moment, active: [Triggers.Active], isLow: Bool) {
      self.now = now
      self.active = active
      self.isLow = isLow
    }
  }

  package enum Verdict: Sendable, Equatable {
    case off
    /// It would be on, if the battery had more.
    case low
    /// The words of the trigger, or nothing when it was the user.
    case on(End, String?)
  }

  private var user: End?
  /// Triggers that the user ended. Each counts again after it was off by itself.
  private var dismissed: Set<Triggers.Name> = []
  private var isStoppedByBattery = false
  /// Turned on by the user although the battery was low already.
  private var ignoresBattery = false

  package init() {}

  /// A length with an end is the end, also for the triggers that are on now.
  package mutating func turnOn(until end: End, _ facts: Facts) {
    user = end
    dismissed = end == .never ? [] : Set(facts.active.map(\.name))
    isStoppedByBattery = false
    ignoresBattery = facts.isLow
  }

  package mutating func turnOff(_ facts: Facts) {
    user = nil
    dismissed = Set(facts.active.map(\.name))
    isStoppedByBattery = false
  }

  package mutating func ended(process: Int32) {
    if case .program(let program) = user, program.process == process { user = nil }
  }

  package mutating func decide(_ facts: Facts) -> Verdict {
    dismissed.formIntersection(facts.active.map(\.name))
    if let left = user?.timeLeft(at: facts.now), left <= 0 { user = nil }
    let trigger = facts.active.filter { !dismissed.contains($0.name) }
    if facts.isLow {
      if !ignoresBattery, user != nil {
        user = nil
        isStoppedByBattery = true
      }
      if let user { return .on(user, nil) }
      return isStoppedByBattery || !trigger.isEmpty ? .low : .off
    }
    ignoresBattery = false
    isStoppedByBattery = false
    if let user { return .on(user, nil) }
    // One without an end says more about how long it lasts than one with.
    guard let last = trigger.max(by: { ($0.end ?? .distantFuture) < ($1.end ?? .distantFuture) })
    else { return .off }
    return .on(last.end.map(End.date) ?? .never, last.words)
  }
}
