package import Foundation

/// Why the lid makes the Mac sleep again.
package enum LidEnd: String, Sendable, Codable, CaseIterable {
  case battery
  case heat
  /// The Mac did not lock when the lid was closed.
  case unlocked
  /// Nobody would be asked for a password.
  case unprotected
  /// The application ended, or was moved or removed.
  case gone
  case time
  /// macOS did not take the request.
  case refused
  /// Somebody or something else than the rules here ended it.
  case stopped
}

/// What stands between a locked Mac and whoever opens it.
package enum Protection: Sendable, Equatable {
  case password
  /// The account has none, so the return key unlocks the Mac.
  case none
  /// A watch nearby unlocks the Mac, and nobody is asked.
  case watch
  /// Nobody can tell whether there is a password without trying one.
  case unknown
}

/// What the guard knows of the protection when macOS is slow to say. One answer that did not come is no reason to let
/// go of a Mac that was certainly protected a moment ago, but three in a row are.
package struct ProtectionMemory: Sendable {
  package static let mostMisses = 3
  private var last: Protection?
  private var misses = 0

  package init() {}

  /// Nothing when macOS did not answer in time.
  package mutating func hear(_ answer: Protection?) -> Protection {
    if let answer {
      last = answer
      misses = 0
      return answer
    }
    misses += 1
    guard let last, misses < Self.mostMisses else { return .unknown }
    return last
  }

  package var isKnown: Bool { last != nil }
}

/// What the guard sees.
package struct LidFacts: Sendable, Equatable {
  package var isClosed = false
  /// A display besides the one in the lid.
  package var hasOutsideDisplay = false
  package var power: Power?
  package var isHot = false
  package var isLocked = false
  package var protection = Protection.password
  /// Seconds since somebody typed or moved the pointer, also from another Mac.
  package var unused: TimeInterval = 0

  package init() {}

  /// Closed and without another display. That is when it may lie in a bag, and nobody works on it.
  package var isAlone: Bool { isClosed && !hasOutsideDisplay }

  /// Closed, and not at a display on a charger, where macOS would keep it awake as well.
  package var isAtRisk: Bool { isClosed && !(hasOutsideDisplay && power?.isOnBattery == false) }
}

package enum LidStep: Sendable, Equatable {
  /// Open, or closed at another display, with the seconds until the next look.
  case open(again: TimeInterval?)
  /// Closed, whether the display has to turn off now, and the seconds until the next look.
  case closed(turnsOff: Bool, again: TimeInterval)
  case end(LidEnd)
}

/// What the application wants of the guard. It can change while the lid is held.
package struct LidPlan: Sendable, Equatable, Codable {
  /// In place of a number, for a guard that finds no plan because the one before it ended.
  package static let none = 0

  /// Tells one plan from the next.
  package let number: Int
  package let application: Int32
  /// The path of its program. When that is gone, so is the application.
  package let program: String
  /// The battery limit in percent.
  package let limit: Int
  /// On the clock that goes on while the Mac sleeps, or nothing when there is no end.
  package let deadline: TimeInterval?

  package init(
    number: Int, application: Int32, program: String, limit: Int, deadline: TimeInterval?
  ) {
    self.number = number
    self.application = application
    self.program = program
    self.limit = limit
    self.deadline = deadline
  }

  package var isValid: Bool {
    application > 0 && program.hasPrefix("/") && 0...100 ~= limit && deadline?.isFinite != false
  }
}

/// Decides whether the Mac may stay awake with its lid closed.
package struct LidRules: Sendable {
  /// How long macOS may take to lock after the display turned off. A Mac that is not locked by then goes to sleep.
  package static let patience: TimeInterval = 5
  /// How long another display has to be gone. One that is switched or plugged again comes back within that time.
  private static let farewell: TimeInterval = 1.5
  /// How long nobody may have used a closed Mac that was unlocked, as over Screen Sharing, until it has to lock again.
  package static let unusedLimit: TimeInterval = 120
  /// How long a closed Mac that was unlocked may stay unlocked, however much it is used. A program that moves the pointer
  /// by itself would keep it open for ever otherwise.
  package static let unlockedLimit: TimeInterval = 15 * 60
  /// How often a closed Mac is looked at. macOS does not tell of everything that unlocks it.
  package static let interval: TimeInterval = 5
  /// In percent. With the lid closed no choice goes below it.
  package static let leastBattery = 10

  private var limit: Int
  private enum Lock {
    /// Not looked at yet, because the Mac is not alone.
    case open
    /// The display was turned off at this moment, and macOS has to lock.
    case asked(TimeInterval)
    case locked
  }

  private var lock = Lock.open
  /// When it was seen unlocked first, after it was locked.
  private var unlockedAt: TimeInterval?
  /// The display was turned off a second time, because the lock came late or the display woke.
  private var hasRetried = false
  /// Closed at another display, until that is really gone.
  private var isAtDesk = false
  private var leftDeskAt: TimeInterval?

  package init(limit: Int) { self.limit = max(limit, Self.leastBattery) }

  package mutating func change(limit: Int) { self.limit = max(limit, Self.leastBattery) }

  package mutating func decide(_ facts: LidFacts, at uptime: TimeInterval) -> LidStep {
    if !facts.isAlone {
      lock = .open
      unlockedAt = nil
      leftDeskAt = nil
      isAtDesk = facts.isClosed
    }
    guard facts.isAtRisk else { return .open(again: nil) }
    // A battery that cannot be read counts as an empty one.
    guard let power = facts.power, !power.isOnBattery || power.level >= limit else {
      return .end(.battery)
    }
    if facts.isHot { return .end(.heat) }
    // Somebody works at the other display, so it must not lock.
    guard facts.isAlone else { return .open(again: nil) }
    if isAtDesk {
      let left = leftDeskAt ?? uptime
      leftDeskAt = left
      let rest = left + Self.farewell - uptime
      if rest > 0 { return .open(again: rest) }
      isAtDesk = false
    }
    guard facts.protection == .password else { return .end(.unprotected) }
    switch lock {
    case .open: return turnOff(uptime)
    case _ where facts.isLocked:
      lock = .locked
      unlockedAt = nil
      return .closed(turnsOff: false, again: Self.interval)
    case .asked(let start):
      let left = start + Self.patience - uptime
      if left > 0 { return .closed(turnsOff: false, again: left) }
      return hasRetried ? .end(.unlocked) : turnOff(uptime, isRetry: true)
    case .locked:
      // Somebody unlocked it, and is left alone for as long as they work, but not for ever.
      let since = unlockedAt ?? uptime
      unlockedAt = since
      let left = min(Self.unusedLimit - facts.unused, since + Self.unlockedLimit - uptime)
      return left <= 0
        ? turnOff(uptime) : .closed(turnsOff: false, again: min(left, Self.interval))
    }
  }

  private mutating func turnOff(_ uptime: TimeInterval, isRetry: Bool = false) -> LidStep {
    lock = .asked(uptime)
    hasRetried = isRetry
    unlockedAt = nil
    return .closed(turnsOff: true, again: Self.patience)
  }
}

/// What the guard tells the application.
package enum LidNews: Sendable, Equatable, Codable {
  /// With the process that holds it, and the plan that it follows.
  case held(Int32, plan: Int)
  /// Closed and alone, or not any more.
  case alone(Bool)
  /// macOS put the Mac to sleep although it was held.
  case slept
  /// With the plan that it followed.
  case ended(LidEnd, plan: Int)
}

/// The lid and the display of this Mac.
@MainActor
package protocol LidMachine: AnyObject {
  /// Called when anything in `facts` may have changed.
  var changed: () -> Void { get set }
  /// Called when macOS is about to sleep because of the lid.
  var fellAsleep: () -> Void { get set }
  var facts: LidFacts { get }
  /// Lets the lid close without sleep, or not any more. Says whether macOS took it.
  func hold(_ isOn: Bool) -> Bool
  /// Turns it off now, which also locks the Mac when it is set to ask for the password at once.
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
  /// The kernel has one switch for the lid, and does not tell when another program or macOS turns it.
  private static let holdInterval: TimeInterval = 60
  /// How far the list of displays may be behind the lid.
  private static let settleDelay: TimeInterval = 2

  private var rules: LidRules
  private var plan: LidPlan
  private let machine: any LidMachine
  private let clock: any Clock
  private let tell: (LidNews) -> Void
  private let finish: (Bool) -> Void
  private var isAlone = false
  private var hasEnded = false
  private var ending: LidEnd?
  private var isFinished = false
  /// Something changed, and what follows from it may not be seen yet.
  private var looksAgain = false

  /// `finish` hears whether macOS took the lid back. When
  /// not, somebody has to try again.
  package init(
    _ plan: LidPlan, machine: any LidMachine, clock: any Clock,
    tell: @escaping (LidNews) -> Void, finish: @escaping (Bool) -> Void
  ) {
    rules = LidRules(limit: plan.limit)
    self.plan = plan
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
    tell(.held(getpid(), plan: plan.number))
    look()
  }

  /// Follows another plan from now on, and holds the lid all the time. One that just ended by its rules begins
  /// again.
  package func follow(_ plan: LidPlan) {
    guard !isFinished, ending != .stopped, ending != .gone else { return }
    self.plan = plan
    if hasEnded {
      hasEnded = false
      rules = LidRules(limit: plan.limit)
      isAlone = false
      return start()
    }
    rules.change(limit: plan.limit)
    look()
    if !hasEnded { tell(.held(getpid(), plan: plan.number)) }
  }

  /// Compares the Mac with the rules. macOS sometimes lets go of the lid by itself, so each look holds it again.
  package func look() {
    guard !hasEnded else { return }
    let left = plan.deadline.map { $0 - clock.now.uptime }
    if let left, left <= 0 { return end(.time) }
    let step = rules.decide(machine.facts, at: clock.now.uptime)
    var next = left
    switch step {
    case .end(let reason): return end(reason)
    case .open(let again):
      tellAlone(false)
      next = [left, again].compactMap(\.self).min()
    case .closed(let turnsOff, let again):
      tellAlone(true)
      if turnsOff { machine.turnDisplayOff() }
      next = [left, again].compactMap(\.self).min()
    }
    guard machine.hold(true) else { return end(.refused) }
    let latest = looksAgain ? Self.settleDelay : Self.holdInterval
    next = min(next ?? latest, latest)
    looksAgain = false
    clock.call(after: next) { [weak self] in self?.look() }
  }

  /// Lets go of the lid. A Mac that is closed and alone then sleeps, also when something else would keep it awake.
  package func end(_ reason: LidEnd) {
    guard !hasEnded else { return }
    hasEnded = true
    ending = reason
    // First, because it removes the plan, and one that is killed from here on must not hold again.
    tell(.ended(reason, plan: plan.number))
    // One that refuses both ways holds nothing.
    let isLetGo = machine.hold(false) || reason == .refused
    guard machine.facts.isAtRisk else {
      clock.call(after: nil) {}
      isFinished = true
      return finish(isLetGo)
    }
    clock.call(after: Self.sleepDelay) { [self] in
      let isLetGo = machine.hold(false) || reason == .refused
      if machine.facts.isAtRisk { machine.sleep() }
      isFinished = true
      finish(isLetGo)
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
  /// Called when the guard that was wished last did not start.
  var failed: () -> Void { get set }
  /// `deadline` as for `LidPlan`. A guard that runs changes its plan and does not let go. Returns the number of the plan
  /// at once, and the last call counts.
  func start(limit: Int, deadline: TimeInterval?) -> Int
  /// The guard said that it holds and which plan it follows. Calls `ended` when its process ends, which launchd may
  /// start again.
  func confirm(_ process: Int32, plan: Int, ended: @escaping @MainActor () -> Void)
  /// The guard ends by itself, and what it still has to do must not be stopped.
  func leave()
  /// Ends every guard, also one that nobody here started, and lets go of the lid.
  func stop()
  /// Returns when what was asked for last is done.
  func settle() async
  /// What macOS does when the display turns off.
  func lock() async -> Lid.Lock
}

/// The wish to stay awake with the lid closed, and what became of it.
package struct Lid: Sendable, Equatable {
  package struct Note: Sendable, Equatable {
    package let words: String
    /// When it matters.
    package let date: Date?
  }

  package fileprivate(set) var isWanted = false
  /// The guard was asked for and did not say anything yet.
  package fileprivate(set) var isStarting = false
  /// When macOS asks for the password after the display turned off. Without it a closed Mac will sleep.
  package enum Lock: Sendable, Equatable {
    case asking
    case atOnce
    case later
    /// The account has no password.
    case never
    /// Whether it has one is not known, because FileVault is off.
    case unsure
    /// A watch unlocks the Mac.
    case watch
    /// macOS did not say.
    case unknown
  }

  package fileprivate(set) var lock = Lock.asking
  /// How many times the setting was asked for and not yet answered. What was known before may be old.
  package fileprivate(set) var checks = 0
  package var isChecking: Bool { checks > 0 }
  /// The guard said that macOS took it.
  package fileprivate(set) var isHeld = false
  package fileprivate(set) var isAlone = false
  /// What happened the last time, until it is switched on again.
  package fileprivate(set) var note: Note?

  package init() {}

  package mutating func want() {
    guard !isWanted else {
      note = nil
      return
    }
    self = Lid()
    isWanted = true
    isStarting = true
  }

  /// A guard that holds goes on holding with its new plan.
  package mutating func plan() { isStarting = !isHeld }

  package mutating func drop() {
    isWanted = false
    lose()
  }

  package mutating func hear(_ news: LidNews, at date: Date) {
    guard isWanted else { return }
    switch news {
    case .held:
      isHeld = true
      isStarting = false
    case .alone(let isAlone): self.isAlone = isAlone
    case .slept: note = Note(words: "macOS went to sleep", date: date)
    case .ended(let reason, _):
      drop()
      if let words = Self.words(reason) { note = Note(words: words, date: date) }
    }
  }

  package mutating func check() { checks += 1 }

  package mutating func know(_ lock: Lock) {
    self.lock = lock
    checks = max(0, checks - 1)
  }

  /// The Mac will stay awake, as far as anybody can know before the lid is closed.
  package var isSure: Bool { isHeld && lock == .atOnce }
  /// Nothing more is to come that could change `isSure` by itself.
  package var isSettled: Bool { !isStarting && lock != .asking && !isChecking }

  /// The process that held it is gone, and with it the certainty.
  package mutating func lose() {
    isStarting = false
    isHeld = false
    isAlone = false
  }

  package mutating func fail() {
    drop()
    note = Note(words: "Could not start. Try again", date: nil)
  }

  private static func words(_ reason: LidEnd) -> String? {
    switch reason {
    case .battery: "Battery was low"
    case .heat: "Mac was too warm"
    case .unlocked: "Mac did not lock"
    case .unprotected: "Mac would open without a password"
    case .refused: "Refused by macOS"
    case .gone, .time, .stopped: nil
    }
  }
}
