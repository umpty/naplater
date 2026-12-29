import Foundation
import NaplaterCore
import Testing

@MainActor
struct KeeperTests {
  let assertions = FakeAssertions()
  let clock = FakeClock()
  let around = FakeSurroundings()
  let lidJob = FakeLidJob()
  let store = PreferencesStore(defaults: FakeStorage())

  func keeper(_ scope: Scope = .macAndDisplay) -> Keeper {
    let keeper = Keeper(
      assertions: assertions, clock: clock, around: around, lidJob: lidJob, store: store)
    store.changed = { [weak keeper] in keeper?.settle() }
    store.update { $0.scope = scope }
    return keeper
  }

  @Test func holdsWhatTheScopeNames() {
    for scope in Scope.allCases {
      let keeper = keeper(scope)
      keeper.turnOn(.endless)
      #expect(keeper.state == .awake(.never, nil))
      #expect(assertions.kinds == Set(scope.kinds.map(\.rawValue)))
      #expect(assertions.limits == [nil])
      keeper.turnOff()
      #expect(keeper.state == .off)
      #expect(assertions.entries.isEmpty)
    }
  }

  @Test func givesTheSystemALimitJustBehind() {
    let keeper = keeper()
    keeper.turnOn(.seconds(900))
    #expect(assertions.limits == [905])
    #expect(keeper.timeLeft == 900)
  }

  @Test func endsByItself() {
    let keeper = keeper()
    var changes = 0
    keeper.changed = { changes += 1 }
    keeper.turnOn(.seconds(900))
    clock.pass(899)
    #expect(keeper.state != .off)
    clock.pass(1)
    #expect(keeper.state == .off)
    #expect(assertions.entries.isEmpty)
    #expect(clock.plannedIn == nil)
    #expect(changes == 2)
  }

  @Test func aLengthIgnoresAChangedClock() {
    let keeper = keeper()
    keeper.turnOn(.seconds(3600))
    clock.set(ahead: 7200)
    keeper.settle()
    #expect(keeper.timeLeft == 3600)
    #expect(assertions.limits == [3605])
  }

  @Test func aTimeFollowsAChangedClock() {
    let keeper = keeper()
    keeper.turnOn(.until(clock.now.date + 7200))
    clock.set(ahead: 3600)
    keeper.settle()
    #expect(keeper.timeLeft == 3600)
    #expect(assertions.limits == [3605])
    #expect(clock.plannedIn == 3600)
    clock.set(ahead: 3600)
    keeper.settle()
    #expect(keeper.state == .off)
  }

  @Test func aTimeInThePastIsOver() {
    let keeper = keeper()
    keeper.turnOn(.until(clock.now.date - 1))
    #expect(keeper.state == .off)
  }

  @Test func neverHasAMomentWithout() {
    let keeper = keeper()
    keeper.turnOn(.endless)
    keeper.turnOn(.seconds(60))
    store.update { $0.scope = .display }
    store.update { $0.scope = .mac }
    #expect(assertions.least >= 1)
    #expect(assertions.kinds == [Assertion.Kind.system.rawValue])
  }

  @Test func asksOnlyOnceForTheSame() {
    let keeper = keeper()
    keeper.turnOn(.seconds(900))
    let before = Set(assertions.entries.keys)
    clock.pass(100)
    keeper.settle()
    #expect(Set(assertions.entries.keys) == before)
  }

  @Test func asksAgainForWhatIsGone() {
    let keeper = keeper()
    keeper.turnOn(.endless)
    assertions.forgetAll()
    keeper.settle()
    #expect(keeper.state == .awake(.never, nil))
    #expect(assertions.entries.count == 2)
  }

  @Test func neverSaysAwakeWithoutTheSystem() {
    for refused in [Assertion.Kind.system, .display] {
      assertions.refuses = [refused]
      let keeper = keeper()
      keeper.turnOn(.endless)
      #expect(keeper.state == .unconfirmed)
      #expect(keeper.timeLeft == nil)
    }
  }

  @Test func neverSaysOffWhileTheSystemHolds() {
    let keeper = keeper()
    keeper.turnOn(.endless)
    assertions.keepsReleased = true
    keeper.turnOff()
    #expect(keeper.state == .unconfirmed)
    assertions.forgetAll()
    keeper.settle()
    #expect(keeper.state == .off)
  }

  /// Nothing else would ask again, and the menu would say that it is not confirmed for ever.
  @Test func letsGoAgainWhenTheSystemRefusedOnce() {
    let keeper = keeper()
    keeper.turnOn(.endless)
    assertions.refusals = 2
    keeper.turnOff()
    #expect(keeper.state == .unconfirmed)
    clock.pass(1)
    #expect(keeper.state == .off && assertions.entries.isEmpty)
  }

  @Test func saysSoWhenTheSystemDoesNotAnswer() {
    let keeper = keeper()
    assertions.answers = false
    keeper.turnOn(.endless)
    #expect(keeper.state == .unconfirmed)
  }

  @Test func staysUntilAProgramQuits() {
    let keeper = keeper()
    keeper.turnOn(.program(Program(process: 77, name: "make")))
    #expect(around.watched == 77)
    #expect(Words.state(of: keeper) == "Until make quits")
    around.end()
    #expect(keeper.state == .off)
    #expect(assertions.entries.isEmpty)
  }

  @Test func aProgramOfBeforeEndsNothing() {
    let keeper = keeper()
    keeper.turnOn(.program(Program(process: 77, name: "make")))
    keeper.turnOn(.endless)
    #expect(around.watched == nil)
    around.end()
    #expect(keeper.state == .awake(.never, nil))
  }

  @Test func followsTheAdapter() {
    around.power = Power(isOnBattery: true, level: 80)
    let keeper = keeper()
    store.update { $0.triggers.onAdapter = true }
    #expect(keeper.state == .off)
    around.power?.isOnBattery = false
    #expect(keeper.state == .awake(.never, "On power adapter"))
    around.power?.isOnBattery = true
    #expect(keeper.state == .off)
    #expect(assertions.entries.isEmpty)
  }

  @Test func stopsBelowTheLimitOfTheBattery() {
    around.power = Power(isOnBattery: true, level: 10)
    let keeper = keeper()
    keeper.turnOn(.endless)
    #expect(keeper.state == .awake(.never, nil))
    around.power?.level = 9
    #expect(keeper.state == .low)
    #expect(assertions.entries.isEmpty)
    around.power?.isOnBattery = false
    #expect(keeper.state == .off)
  }

  @Test func plansTheNextChangeOfASchedule() {
    let calendar = Calendar.autoupdatingCurrent
    let minutes =
      calendar.component(.hour, from: clock.now.date) * 60
      + calendar.component(.minute, from: clock.now.date)
    let start = (minutes + 60) % 1440
    let keeper = keeper()
    store.update {
      $0.triggers.schedules = [
        Schedule(days: Set(1...7), start: start, end: (start + 60) % 1440)
      ]
    }
    #expect(keeper.state == .off)
    clock.pass(clock.plannedIn ?? 0)
    #expect(keeper.timeLeft == 3600)
    clock.pass(3600)
    #expect(keeper.state == .off)
    #expect(assertions.entries.isEmpty)
  }

  @Test func theGuardRunsOnlyWhileItIsOn() {
    let keeper = keeper(.display)
    keeper.turnOnWithLid(.seconds(600))
    #expect(lidJob.running?.limit == 10)
    #expect(lidJob.running?.deadline == clock.now.uptime + 605)
    #expect(assertions.kinds.count == 2)
    #expect(Words.lid(keeper.lid) == "Starting")
    keeper.hear(.held(5, plan: 1))
    #expect(keeper.lid.isHeld && Words.lid(keeper.lid) == nil)
    clock.pass(600)
    #expect(keeper.state == .off)
    #expect(lidJob.running == nil)
    #expect(!keeper.lid.isWanted)
    keeper.turnOn(.endless)
    #expect(lidJob.running == nil)
  }

  @Test func theLidIsOffByDefaultAndTurnsItOn() {
    let keeper = keeper()
    keeper.turnOn(.endless)
    #expect(lidJob.starts == 0)
    keeper.turnOnWithLid()
    #expect(lidJob.starts == 1 && lidJob.running?.deadline == nil)
    keeper.turnOffLid()
    #expect(lidJob.running == nil && keeper.state == .awake(.never, nil))
    keeper.turnOff()
    keeper.turnOnWithLid()
    #expect(keeper.state == .awake(.never, nil) && lidJob.running != nil)
  }

  @Test func theGuardGetsTheNewEnd() {
    let keeper = keeper()
    keeper.turnOnWithLid(.seconds(600))
    keeper.settle()
    store.update { $0.scope = .mac }
    #expect(lidJob.starts == 1)
    keeper.turnOn(.seconds(900))
    #expect(lidJob.starts == 2 && lidJob.running?.deadline == clock.now.uptime + 905)
    store.update { $0.batteryLimit = 40 }
    #expect(lidJob.starts == 3 && lidJob.running?.limit == 40)
    keeper.turnOn(.until(clock.now.date + 900))
    clock.set(ahead: 300)
    keeper.settle()
    #expect(lidJob.running?.deadline == clock.now.uptime + 605)
  }

  @Test func inAClosedMacTheDisplayMayTurnOff() {
    let keeper = keeper()
    keeper.turnOnWithLid()
    keeper.hear(.held(5, plan: 1))
    keeper.hear(.alone(true))
    #expect(assertions.kinds == [Assertion.Kind.system.rawValue])
    keeper.hear(.alone(false))
    #expect(assertions.kinds.count == 2)
  }

  @Test(arguments: [
    (LidEnd.battery, "Battery was low"), (.heat, "Mac was too warm"),
    (.unlocked, "Mac did not lock"), (.unprotected, "Mac would open without a password"),
    (.refused, "Refused by macOS"),
  ])
  func whatTheGuardEndsIsOverAndSaid(reason: LidEnd, words: String) {
    let keeper = keeper()
    keeper.turnOnWithLid()
    keeper.hear(.held(5, plan: 1))
    keeper.hear(.ended(reason, plan: 1))
    #expect(keeper.state == .off)
    #expect(assertions.entries.isEmpty)
    #expect(Words.lid(keeper.lid) == "\(words), \(Words.time(clock.now.date))")
    keeper.turnOnWithLid()
    #expect(keeper.lid.note == nil)
  }

  @Test func newsOfAnOldGuardChangesNothing() {
    let keeper = keeper()
    keeper.turnOn(.endless)
    keeper.hear(.ended(.gone, plan: 1))
    keeper.hear(.held(5, plan: 1))
    #expect(keeper.state == .awake(.never, nil))
    #expect(!keeper.lid.isHeld)
  }

  @Test func aDeadGuardIsNotConfirmed() {
    let keeper = keeper()
    keeper.turnOnWithLid()
    keeper.hear(.held(5, plan: 1))
    lidJob.die()
    #expect(!keeper.lid.isHeld)
    #expect(Words.lid(keeper.lid) == "Not confirmed. Turn it off and on")
    keeper.hear(.held(6, plan: 1))
    #expect(keeper.lid.isHeld)
  }

  @Test func saysWhenTheGuardDoesNotStart() {
    let keeper = keeper()
    keeper.turnOnWithLid()
    lidJob.failed()
    #expect(!keeper.lid.isWanted && lidJob.running == nil)
    #expect(keeper.state == .awake(.never, nil))
    #expect(Words.lid(keeper.lid) == "Could not start. Try again")
    keeper.turnOnWithLid()
    #expect(Words.lid(keeper.lid) == "Starting" && lidJob.running != nil)
    keeper.turnOffLid()
    lidJob.failed()
    #expect(Words.lid(keeper.lid) == nil)
    lidJob.hasLid = false
    keeper.turnOnWithLid()
    #expect(lidJob.running == nil)
  }

  /// A menu, a timer or a notice of macOS can come while the guard starts.
  @Test func startsOneGuardWhateverHappensMeanwhile() {
    let keeper = keeper()
    lidJob.during = { [weak keeper] in
      keeper?.settle()
      keeper?.settle()
    }
    keeper.turnOnWithLid()
    #expect(lidJob.starts == 1 && lidJob.running != nil)
    #expect(keeper.lid.isWanted && keeper.lid.note == nil)
  }

  @Test func endsWithoutTheLid() async {
    let keeper = keeper()
    keeper.turnOnWithLid()
    await keeper.end()
    #expect(lidJob.running == nil && !keeper.lid.isWanted)
  }

  @Test func remembersAtTheEndWhetherTheLidWasWished() async {
    let keeper = keeper()
    await keeper.end()
    #expect(!keeper.heldAtEnd)
    keeper.turnOnWithLid()
    await keeper.end()
    #expect(keeper.heldAtEnd)
  }

  @Test func saysBeforeTheLidClosesThatTheMacWillSleep() async throws {
    let keeper = keeper()
    lidJob.locks = .later
    keeper.turnOnWithLid()
    keeper.hear(.held(5, plan: 1))
    let start = ContinuousClock.now
    while keeper.lid.lock != .later {
      try #require(ContinuousClock.now - start < .seconds(60))
      try await Task.sleep(for: .milliseconds(1))
    }
    #expect(Words.lid(keeper.lid) == "Will sleep: password is not asked immediately")
    lidJob.locks = .atOnce
    keeper.askAboutLock()
    while keeper.lid.lock == .later {
      try #require(ContinuousClock.now - start < .seconds(60))
      try await Task.sleep(for: .milliseconds(1))
    }
    #expect(Words.lid(keeper.lid) == nil)
  }

  @Test func neverPromisesTheLidBeforeTheSettingWasReadAgain() async throws {
    let keeper = keeper()
    keeper.turnOnWithLid()
    keeper.hear(.held(5, plan: 1))
    let start = ContinuousClock.now
    while !(Report(keeper, scope: .mac).withLid) {
      try #require(ContinuousClock.now - start < .seconds(60))
      try await Task.sleep(for: .milliseconds(1))
    }
    lidJob.locks = .later
    keeper.askAboutLock()
    let asked = Report(keeper, scope: .mac)
    #expect(!asked.withLid && !asked.isLidSettled)
    while keeper.lid.isChecking {
      try #require(ContinuousClock.now - start < .seconds(60))
      try await Task.sleep(for: .milliseconds(1))
    }
    let known = Report(keeper, scope: .mac)
    #expect(!known.withLid && known.isLidSettled)
    #expect(known.lidWords == "Will sleep: password is not asked immediately")
  }

  /// Between two guards a closed Mac would sleep.
  @Test func anotherEndNeverEndsTheGuard() {
    let keeper = keeper()
    keeper.turnOnWithLid(.seconds(600))
    keeper.hear(.held(5, plan: 1))
    keeper.hear(.alone(true))
    keeper.turnOn(.seconds(900))
    #expect(keeper.lid.isHeld)
    keeper.turnOnWithLid(.until(clock.now.date + 1200))
    #expect(keeper.lid.isHeld)
    clock.set(ahead: 3)
    keeper.settle()
    store.update { $0.batteryLimit = 40 }
    #expect(keeper.lid.isHeld && keeper.lid.isWanted)
    #expect(lidJob.stops == 0 && lidJob.starts == 5)
    keeper.turnOff()
    #expect(lidJob.stops == 1)
  }

  /// It still has to put the Mac to sleep.
  @Test(arguments: LidEnd.allCases)
  func aGuardThatEndsByItselfIsNotStopped(reason: LidEnd) {
    let keeper = keeper()
    keeper.turnOnWithLid()
    keeper.hear(.held(5, plan: 1))
    keeper.hear(.ended(reason, plan: 1))
    #expect(keeper.state == .off && lidJob.running == nil)
    #expect(lidJob.stops == 0)
  }

  @Test func theSameWishAgainChangesNothing() {
    let keeper = keeper()
    keeper.turnOnWithLid(.endless)
    keeper.hear(.held(5, plan: 1))
    keeper.turnOnWithLid(.endless)
    #expect(keeper.lid.isHeld && !keeper.lid.isStarting)
    #expect(lidJob.starts == 1)
  }

  /// One that launchd started again after it was killed, while nobody wants it.
  @Test func aGuardThatNobodyWantsIsStopped() {
    let keeper = keeper()
    keeper.turnOn(.endless)
    let before = lidJob.calls
    keeper.hear(.held(5, plan: 1))
    #expect(lidJob.calls == before + 1 && !keeper.lid.isWanted)
  }

  @Test func offAlwaysEndsTheGuard() {
    let keeper = keeper()
    keeper.turnOff()
    #expect(lidJob.calls == 1)
    keeper.turnOnWithLid()
    keeper.hear(.held(5, plan: 1))
    keeper.hear(.ended(.battery, plan: 1))
    let before = lidJob.calls
    keeper.turnOff()
    #expect(lidJob.calls == before + 1)
    lidJob.hasLid = false
    keeper.turnOff()
    #expect(lidJob.calls == before + 1)
  }

  /// Killed after it let go and before it said so. Another one must not hold again.
  @Test func aGuardWithoutAPlanSpeaksForTheOneBefore() {
    let keeper = keeper()
    keeper.turnOnWithLid()
    keeper.hear(.held(5, plan: 1))
    keeper.hear(.ended(.gone, plan: LidPlan.none))
    #expect(!keeper.lid.isWanted && keeper.state == .off && lidJob.running == nil)
    #expect(lidJob.starts == 1)
  }

  /// Turned off and on again before the last words of the first guard came.
  @Test func theLastWordsOfTheOneBeforeEndNothing() {
    let keeper = keeper()
    keeper.turnOnWithLid()
    keeper.hear(.held(5, plan: 1))
    keeper.turnOff()
    keeper.turnOnWithLid()
    keeper.hear(.ended(.stopped, plan: 1))
    #expect(keeper.lid.isWanted && keeper.state == .awake(.never, nil))
    keeper.hear(.held(6, plan: 2))
    #expect(keeper.lid.isHeld)
  }

  @Test(arguments: [
    (Lid.Lock.never, "Will sleep: account has no password"),
    (.unsure, "Will sleep: turn on FileVault first"),
    (.watch, "Will sleep: a watch unlocks this Mac"),
    (.unknown, "Will sleep unless the Mac locks at once"),
  ])
  func neverPromisesWhatTheLockCannotKeep(lock: Lid.Lock, words: String) async throws {
    let keeper = keeper()
    lidJob.locks = lock
    keeper.turnOnWithLid()
    keeper.hear(.held(5, plan: 1))
    let start = ContinuousClock.now
    while !keeper.lid.isSettled {
      try #require(ContinuousClock.now - start < .seconds(60))
      try await Task.sleep(for: .milliseconds(1))
    }
    #expect(!keeper.lid.isSure && Words.lid(keeper.lid) == words)
  }
}
