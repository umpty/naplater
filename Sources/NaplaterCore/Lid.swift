package import Foundation

/// Why the lid makes the Mac sleep again.
package enum LidEnd: String, Sendable, Codable, CaseIterable {
  case battery
  case heat
  /// The Mac did not lock when the lid was closed.
  case unlocked
  /// The application ended, or was moved or removed.
  case gone
  case time
  /// macOS did not take the request.
  case refused
  /// Somebody or something else than the rules here ended it.
  case stopped
}

/// What the guard sees.
package struct LidFacts: Sendable, Equatable {
  package var isClosed = false
  /// A display besides the one in the lid.
  package var hasOutsideDisplay = false
  package var power: Power?
  package var isHot = false
  package var isLocked = false

  package init() {}

  /// Closed, and nobody works on it at another display. That is when it may lie in a bag.
  package var isAlone: Bool { isClosed && !(hasOutsideDisplay && power?.isOnBattery == false) }
}

package enum LidStep: Sendable, Equatable {
  case open
  /// Closed, with what has to be done once and the seconds until the next look.
  case closed(locks: Bool, again: TimeInterval?)
  case end(LidEnd)
}

/// Decides whether the Mac may stay awake with its lid closed.
package struct LidRules: Sendable {
  /// How long locking may take. A Mac that is not locked by then goes to sleep.
  package static let patience: TimeInterval = 5
  /// In percent. With the lid closed no choice goes below it.
  package static let leastBattery = 10

  private let limit: Int
  private var closedAt: TimeInterval?
  private var wasLocked = false

  package init(limit: Int) { self.limit = max(limit, Self.leastBattery) }

  package mutating func decide(_ facts: LidFacts, at uptime: TimeInterval) -> LidStep {
    guard facts.isAlone else {
      closedAt = nil
      wasLocked = false
      return .open
    }
    // A battery that cannot be read counts as an empty one.
    guard let power = facts.power, !power.isOnBattery || power.level >= limit else {
      return .end(.battery)
    }
    if facts.isHot { return .end(.heat) }
    let isNew = closedAt == nil
    let start = closedAt ?? uptime
    closedAt = start
    // Whoever unlocks it later knew the password.
    if facts.isLocked { wasLocked = true }
    if wasLocked { return .closed(locks: false, again: nil) }
    let left = start + Self.patience - uptime
    return left <= 0 ? .end(.unlocked) : .closed(locks: isNew, again: left)
  }
}

/// What the guard tells the application.
package enum LidNews: Sendable, Equatable, Codable {
  /// With the process that holds it.
  case held(Int32)
  /// Closed and alone, or not any more.
  case alone(Bool)
  /// macOS put the Mac to sleep although it was held.
  case slept
  case ended(LidEnd)
}

/// The lid, the lock and the display of this Mac.
@MainActor
package protocol LidMachine: AnyObject {
  /// Called when anything in `facts` may have changed.
  var changed: () -> Void { get set }
  /// Called when macOS is about to sleep because of the lid.
  var fellAsleep: () -> Void { get set }
  var facts: LidFacts { get }
  /// Lets the lid close without sleep, or not any more. Says whether macOS took it.
  func hold(_ isOn: Bool) -> Bool
  func lock()
  func turnDisplayOff()
  /// Sleeps now, whoever wants the Mac awake.
  func sleep()
}

/// Holds the lid for as long as the rules allow, and always lets go of it. Runs in a process of its own, so that it
/// still works when the application does not.
@MainActor
package final class LidGuard {
  /// How long macOS gets to put the Mac to sleep by itself after the lid counts again.
  private static let sleepDelay: TimeInterval = 5
  /// How far the list of displays may be behind the lid.
  private static let settleDelay: TimeInterval = 2

  private var rules: LidRules
  private let deadline: TimeInterval?
  private let machine: any LidMachine
  private let clock: any Clock
  private let tell: (LidNews) -> Void
  private let finish: () -> Void
  private var isAlone = false
  private var hasEnded = false
  /// Something changed, and what follows from it may not be seen yet.
  private var looksAgain = false

  /// `deadline` is on the clock that goes on while the Mac sleeps.
  package init(
    limit: Int, deadline: TimeInterval?, machine: any LidMachine, clock: any Clock,
    tell: @escaping (LidNews) -> Void, finish: @escaping () -> Void
  ) {
    rules = LidRules(limit: limit)
    self.deadline = deadline
    self.machine = machine
    self.clock = clock
    self.tell = tell
    self.finish = finish
  }

  /// Does nothing when the application was gone before it began.
  package func start() {
    guard !hasEnded else { return }
    machine.changed = { [weak self] in
      self?.looksAgain = true
      self?.look()
    }
    machine.fellAsleep = { [weak self] in self?.tell(.slept) }
    guard machine.hold(true) else { return end(.refused) }
    tell(.held(getpid()))
    look()
  }

  /// Compares the Mac with the rules. macOS sometimes lets go of the lid by itself, so each look holds it again.
  package func look() {
    guard !hasEnded else { return }
    let left = deadline.map { $0 - clock.now.uptime }
    if let left, left <= 0 { return end(.time) }
    let step = rules.decide(machine.facts, at: clock.now.uptime)
    var next = left
    switch step {
    case .end(let reason): return end(reason)
    case .open: tellAlone(false)
    case .closed(let locks, let again):
      tellAlone(true)
      if locks {
        machine.lock()
        machine.turnDisplayOff()
      }
      next = [left, again].compactMap(\.self).min()
    }
    guard machine.hold(true) else { return end(.refused) }
    if looksAgain { next = min(next ?? Self.settleDelay, Self.settleDelay) }
    looksAgain = false
    clock.call(after: next) { [weak self] in self?.look() }
  }

  /// Lets go of the lid. A Mac that is closed and alone then sleeps, also when something else would keep it awake.
  package func end(_ reason: LidEnd) {
    guard !hasEnded else { return }
    hasEnded = true
    _ = machine.hold(false)
    tell(.ended(reason))
    guard machine.facts.isAlone else {
      clock.call(after: nil) {}
      return finish()
    }
    clock.call(after: Self.sleepDelay) { [self] in
      _ = machine.hold(false)
      if machine.facts.isAlone { machine.sleep() }
      finish()
    }
  }

  private func tellAlone(_ isAlone: Bool) {
    guard isAlone != self.isAlone else { return }
    self.isAlone = isAlone
    tell(.alone(isAlone))
  }
}

/// Starts and ends the guard.
@MainActor
package protocol LidJob: AnyObject {
  /// A Mac without a lid has nothing to hold.
  var hasLid: Bool { get }
  /// `deadline` as for `LidGuard`. Replaces a guard that runs.
  func start(limit: Int, deadline: TimeInterval?) throws
  /// Calls `ended` when the process of the guard ends, which launchd may start again.
  func watch(_ process: Int32, ended: @escaping @MainActor () -> Void)
  /// Returns after the guard let go.
  func stop()
}

/// The wish to stay awake with the lid closed, and what became of it.
package struct Lid: Sendable, Equatable {
  package struct Note: Sendable, Equatable {
    package let words: String
    package let date: Date
  }

  package fileprivate(set) var isWanted = false
  /// The guard said that macOS took it.
  package fileprivate(set) var isHeld = false
  package fileprivate(set) var isAlone = false
  /// What happened the last time, until it is switched on again.
  package fileprivate(set) var note: Note?

  package init() {}

  package mutating func want() {
    self = Lid()
    isWanted = true
  }

  package mutating func drop() {
    isWanted = false
    isHeld = false
    isAlone = false
  }

  package mutating func hear(_ news: LidNews, at date: Date) {
    guard isWanted else { return }
    switch news {
    case .held: isHeld = isWanted
    case .alone(let isAlone): self.isAlone = isAlone
    case .slept: note = Note(words: "macOS went to sleep", date: date)
    case .ended(let reason):
      drop()
      if let words = Self.words(reason) { note = Note(words: words, date: date) }
    }
  }

  /// The process that held it is gone, and with it the certainty.
  package mutating func lose() {
    isHeld = false
    isAlone = false
  }

  package mutating func fail(at date: Date) {
    drop()
    note = Note(words: "Not possible", date: date)
  }

  private static func words(_ reason: LidEnd) -> String? {
    switch reason {
    case .battery: "Battery was low"
    case .heat: "Mac was too warm"
    case .unlocked: "Mac did not lock"
    case .refused: "Not allowed by macOS"
    case .gone, .time, .stopped: nil
    }
  }
}
