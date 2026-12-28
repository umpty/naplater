package import Foundation

@MainActor
package protocol Clock: AnyObject {
  var now: Moment { get }
  /// Calls `action` once after `delay` seconds, counted while the Mac sleeps too. Replaces the call that was planned.
  func call(after delay: TimeInterval?, _ action: @escaping @MainActor () -> Void)
}

/// What happens around the program that decides about sleep.
@MainActor
package protocol Surroundings: AnyObject {
  /// Called when the power or the running programs changed.
  var changed: () -> Void { get set }
  /// Nothing when there is no battery.
  var power: Power? { get }
  /// Identifiers of the applications that run.
  var running: Set<String> { get }
  /// Calls `ended` once when the process ends, or at once when it is not there. Replaces the process before it.
  func watch(_ process: Int32?, ended: @escaping @MainActor () -> Void)
}

/// Keeps the Mac awake for as long as it should be, and knows from macOS whether it is.
@MainActor
package final class Keeper {
  package enum State: Sendable, Equatable {
    case off
    /// The battery is below the limit, so what would keep the Mac awake does not.
    case low
    /// With the words of the trigger, or nothing when it was the user.
    case awake(End, String?)
    /// The list of macOS does not show what was asked for.
    case unconfirmed
  }

  private struct Hold {
    let ids: [Assertion.Kind: UInt32]
    let end: End
    let deadline: TimeInterval?
  }

  private static let name = "naplater"
  /// Differences between both clocks that are not worth a new request.
  private static let tolerance: TimeInterval = 1
  /// How much later macOS ends it by itself. Without it there would be a moment without between two schedules.
  private static let grace: TimeInterval = 5

  package private(set) var state = State.off
  package private(set) var lid = Lid() { didSet { if lid != oldValue { changed() } } }
  package var changed: () -> Void = {}
  private var rules = Rules()
  private var held: Hold?
  /// What was let go of and has to be gone from the list.
  private var released: Set<UInt32> = []
  private let assertions: any Assertions
  private let clock: any Clock
  private let around: any Surroundings
  private let store: PreferencesStore
  private let lidJob: any LidJob
  /// What the guard was started with, and the number of its plan.
  private var guarded: (deadline: TimeInterval?, limit: Int, plan: Int)?

  package init(
    assertions: any Assertions, clock: any Clock, around: any Surroundings, lidJob: any LidJob,
    store: PreferencesStore
  ) {
    self.lidJob = lidJob
    self.assertions = assertions
    self.clock = clock
    self.around = around
    self.store = store
    around.changed = { [weak self] in self?.settle() }
    lidJob.failed = { [weak self] in self?.lidFailed() }
  }

  package var timeLeft: TimeInterval? {
    guard case .awake(let end, _) = state else { return nil }
    return end.timeLeft(at: clock.now)
  }

  package var endDate: Date? {
    guard case .awake(let end, _) = state else { return nil }
    return end.date(at: clock.now)
  }

  package var date: Date { clock.now.date }
  package var power: Power? { around.power }

  package func turnOn(_ length: Length) {
    let end = length.end(from: clock.now)
    rules.turnOn(until: end, facts().facts)
    if case .program(let program) = end {
      around.watch(program.process) { [weak self] in
        self?.rules.ended(process: program.process)
        self?.settle()
      }
    } else {
      around.watch(nil) {}
    }
    settle()
  }

  package func turnOff() {
    // Also when there should be none. One that nobody knows of ends here.
    if hasLid { letGoOfLid() }
    turnOffRules()
  }

  private func turnOffRules() {
    rules.turnOff(facts().facts)
    around.watch(nil) {}
    settle()
  }

  private static let releaseRetry: TimeInterval = 1

  package func toggle() {
    switch state {
    case .off, .low: turnOn(store.current.onLength)
    case .awake, .unconfirmed: turnOff()
    }
  }

  package var hasLid: Bool { lidJob.hasLid }

  /// Lets the lid close without sleep for as long as it is on now, and turns it on when it is off.
  package func turnOnWithLid(_ length: Length? = nil) {
    guard hasLid else { return }
    lid.want()
    defer { askAboutLock() }
    if let length { return turnOn(length) }
    if isOn { settle() } else { turnOn(store.current.onLength) }
  }

  private func lidFailed() {
    guard lid.isWanted else { return }
    lidJob.stop()
    guarded = nil
    lid.fail()
    settle()
  }

  /// Ends a guard that a killed copy left behind.
  package func letGoOfLid() {
    guarded = nil
    lid.drop()
    lidJob.stop()
  }

  /// Whether the lid was wished when the program began to end, which a stuck launchd may leave held.
  package private(set) var heldAtEnd = false

  /// Before the program ends.
  package func end() async {
    heldAtEnd = lid.isWanted
    letGoOfLid()
    await lidJob.settle()
  }

  /// The setting can change at any time, and macOS does not tell.
  package func askAboutLock() {
    guard lid.isWanted else { return }
    lid.check()
    Task { [weak self, lidJob] in
      let lock = await lidJob.lock()
      self?.lid.know(lock)
    }
  }

  package func turnOffLid() {
    letGoOfLid()
    settle()
  }

  private var isOn: Bool {
    switch state {
    case .off, .low: false
    case .awake, .unconfirmed: true
    }
  }

  /// The guard ends what keeps the Mac awake too: with a low or hot Mac in a bag nothing of it may go on.
  package func hear(_ news: LidNews) {
    guard lid.isWanted else {
      if case .held = news { lidJob.stop() }
      return
    }
    // The last words of the one before. One without a plan speaks for a guard that was killed before it could.
    if case .ended(_, let plan) = news, plan != guarded?.plan, plan != LidPlan.none { return }
    lid.hear(news, at: clock.now.date)
    switch news {
    case .held(let process, let plan) where lid.isHeld:
      lidJob.confirm(process, plan: plan) { [weak self] in self?.lid.lose() }
    case .ended:
      // It still puts a closed Mac to sleep, and stopping it now would prevent that.
      guarded = nil
      lidJob.leave()
      turnOffRules()
    case .held, .alone, .slept: settle()
    }
  }

  /// The guard runs exactly as long as it is wanted and the Mac is kept awake, and knows the end by itself.
  private func settleLid(_ end: End?, at now: Moment) {
    guard lid.isWanted, let end else {
      if guarded != nil { lidJob.stop() }
      guarded = nil
      lid.drop()
      return
    }
    let limit = store.current.batteryLimit
    let deadline = end.timeLeft(at: now).map { now.uptime + $0 + Self.grace }
    if let guarded, guarded.limit == limit, (guarded.deadline == nil) == (deadline == nil),
      abs((guarded.deadline ?? 0) - (deadline ?? 0)) <= Self.tolerance
    {
      return
    }
    lid.plan()
    // Known before the guard starts, because whatever happens meanwhile must not start another one.
    guarded = (deadline, limit, 0)
    let plan = lidJob.start(limit: limit, deadline: deadline)
    guarded?.plan = plan
  }

  /// What macOS is asked to prevent. In a closed Mac the display may turn off, and only the Mac stays awake.
  private var kinds: Set<Assertion.Kind> {
    if lid.isAlone { return [.system] }
    return lid.isWanted ? store.current.scope.kinds.union([.system]) : store.current.scope.kinds
  }

  private func facts() -> (facts: Rules.Facts, change: Date?) {
    let now = clock.now
    let power = around.power
    let preferences = store.current
    let (active, change) = preferences.triggers.active(
      at: now.date, .autoupdatingCurrent, power: power, running: around.running)
    let isLow = power.map { $0.isOnBattery && $0.level < preferences.batteryLimit } ?? false
    return (Rules.Facts(now: now, active: active, isLow: isLow), change)
  }

  /// Brings macOS in line with what is wanted, and reads back what became of it. Called whenever something changed.
  package func settle() {
    let (facts, change) = facts()
    let verdict = rules.decide(facts)
    let now = facts.now
    var left: TimeInterval?
    if case .on(let end, _) = verdict {
      settleLid(end, at: now)
      left = end.timeLeft(at: now)
      if !isHeld(until: end, at: now) { hold(until: end, at: now) }
    } else {
      settleLid(nil, at: now)
      release(held)
      held = nil
    }
    let next = [left, change.map { $0.timeIntervalSince(now.date) }].compactMap(\.self).min()
    clock.call(after: next) { [weak self] in self?.settle() }
    let state = readBack(verdict)
    if !released.isEmpty {
      clock.call(after: min(next ?? Self.releaseRetry, Self.releaseRetry)) { [weak self] in
        self?.settle()
      }
    }
    let isChanged = state != self.state
    self.state = state
    if isChanged { changed() }
  }

  /// What else keeps the Mac awake now. Nothing when macOS does not answer.
  package func others(owner: (Int32) -> Owner?) -> [Holder]? {
    assertions.list().map { Holder.all(in: $0, besides: getpid(), owner: owner) }
  }

  private func isHeld(until end: End, at now: Moment) -> Bool {
    guard let held, held.end == end, isListed(held) else { return false }
    guard let deadline = held.deadline, let left = end.timeLeft(at: now) else { return true }
    return abs(deadline - now.uptime - left) <= Self.tolerance
  }

  /// Asks for the new ones first and lets go of the old ones after, so that there is no moment without.
  private func hold(until end: End, at now: Moment) {
    let left = end.timeLeft(at: now)
    var ids: [Assertion.Kind: UInt32] = [:]
    for kind in kinds {
      ids[kind] = try? assertions.hold(kind, name: Self.name, limit: left.map { $0 + Self.grace })
    }
    let old = held
    held = Hold(ids: ids, end: end, deadline: left.map { now.uptime + $0 })
    release(old)
  }

  private func release(_ hold: Hold?) {
    for id in hold?.ids.values ?? [:].values {
      assertions.release(id)
      released.insert(id)
    }
  }

  private func isListed(_ hold: Hold) -> Bool {
    guard Set(hold.ids.keys) == kinds, let list = assertions.list() else {
      return false
    }
    return Set(list.map(\.id)).isSuperset(of: hold.ids.values)
  }

  private func readBack(_ verdict: Rules.Verdict) -> State {
    if let list = assertions.list() {
      released.formIntersection(list.map(\.id))
      guard released.isEmpty else {
        // macOS did not take it back, and nothing else would ask again.
        for id in released { assertions.release(id) }
        return .unconfirmed
      }
    }
    switch verdict {
    case .off: return .off
    case .low: return .low
    case .on(let end, let words):
      return held.map(isListed) == true ? .awake(end, words) : .unconfirmed
    }
  }
}
