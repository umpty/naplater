import Foundation
import NaplaterCore
import Testing

@MainActor
struct LidTests {
  let machine = FakeLidMachine()
  let clock = FakeClock()

  init() { machine.facts.power = Power(isOnBattery: true, level: 80) }

  private final class Log {
    var news: [LidNews] = []
    var isFinished = false
    var isLetGo = false
    /// Without the process of the guard, which is that of the test.
    var ended: LidEnd? {
      if case .ended(let reason, _) = news.last { return reason }
      return nil
    }
  }

  private func plan(_ number: Int, limit: Int = 10, deadline: TimeInterval? = nil) -> LidPlan {
    LidPlan(number: number, application: 1, program: "/a", limit: limit, deadline: deadline)
  }

  private func start(limit: Int = 0, deadline: TimeInterval? = nil) -> (LidGuard, Log) {
    let log = Log()
    let lid = LidGuard(
      plan(1, limit: limit, deadline: deadline), machine: machine, clock: clock,
      tell: { log.news.append($0) },
      finish: {
        log.isFinished = true
        log.isLetGo = $0
      })
    lid.start()
    return (lid, log)
  }

  @Test func closingTurnsTheDisplayOffOnce() {
    let (lid, log) = start()
    #expect(machine.isHeld && log.news == [.held(getpid(), plan: 1)])
    machine.change { $0.isClosed = true }
    machine.change { $0.power?.level = 79 }
    clock.pass(3600)
    #expect(machine.done == ["hold", "display off"])
    machine.change {
      $0.isClosed = false
      $0.isLocked = false
    }
    #expect(log.news == [.held(getpid(), plan: 1), .alone(true), .alone(false)])
    machine.change { $0.isClosed = true }
    #expect(machine.done.count == 3 && machine.isHeld)
    withExtendedLifetime(lid) {}
  }

  @Test func oneSlowAnswerEndsNothing() {
    var memory = ProtectionMemory()
    #expect(memory.hear(.password) == .password)
    #expect(memory.hear(nil) == .password)
    #expect(memory.hear(nil) == .password)
    #expect(memory.hear(.password) == .password)
    #expect(memory.hear(nil) == .password)
    #expect(memory.hear(nil) == .password)
    #expect(memory.hear(nil) == .unknown)
    #expect(memory.hear(.password) == .password)
    var unasked = ProtectionMemory()
    #expect(unasked.hear(nil) == .unknown && !unasked.isKnown)
  }

  @Test func aMacThatDoesNotLockSleeps() {
    machine.locks = false
    let (lid, log) = start()
    machine.change { $0.isClosed = true }
    clock.pass(4.9)
    #expect(machine.isHeld)
    clock.pass(0.2)
    // A second try, because the lock can come late.
    #expect(machine.isHeld && machine.done == ["hold", "display off", "display off"])
    clock.pass(4.9)
    #expect(machine.isHeld)
    clock.pass(0.2)
    #expect(
      !machine.isHeld && log.ended == .unlocked
        && machine.done.filter { $0 == "display off" }.count == 2)
    withExtendedLifetime(lid) {}
  }

  /// As over Screen Sharing.
  @Test func whoeverUnlocksItMayGoOnWhileTheyWork() {
    let (lid, log) = start()
    machine.change { $0.isClosed = true }
    clock.pass(3)
    machine.facts.isLocked = false
    machine.facts.unused = 100
    clock.pass(60)
    #expect(machine.isHeld && machine.done == ["hold", "display off"])
    machine.facts.unused = LidRules.unusedLimit
    clock.pass(LidRules.interval)
    #expect(machine.done == ["hold", "display off", "display off"])
    clock.pass(3600)
    #expect(machine.isHeld && log.ended == nil && machine.done.count == 3)
    withExtendedLifetime(lid) {}
  }

  @Test func aLockThatComesLateStaysOpenForTheSecondTry() {
    machine.locks = false
    let (lid, log) = start()
    machine.change { $0.isClosed = true }
    clock.pass(5.1)
    machine.facts.isLocked = true
    clock.pass(5)
    #expect(machine.isHeld && log.ended == nil)
    withExtendedLifetime(lid) {}
  }

  /// A program that moves the pointer by itself is use for ever.
  @Test func aMacThatStaysUnlockedLocksAgainAfterTheLongestTime() {
    func work(_ seconds: TimeInterval) {
      for _ in 0..<Int(seconds / 5) { clock.pass(5) }
    }
    let (lid, log) = start()
    machine.change { $0.isClosed = true }
    clock.pass(3)
    machine.facts.isLocked = false
    machine.facts.unused = 0
    work(840)
    #expect(machine.isHeld && machine.done == ["hold", "display off"])
    work(70)
    #expect(machine.done == ["hold", "display off", "display off"])
    work(60)
    machine.facts.isLocked = false
    work(840)
    #expect(machine.done.count == 3 && log.ended == nil)
    work(70)
    #expect(machine.done.count == 4 && machine.isHeld && log.ended == nil)
    withExtendedLifetime(lid) {}
  }

  /// Nobody was told that it was unlocked, or that it asks for nothing any more.
  @Test func aMacThatDoesNotLockAgainSleeps() {
    let (lid, log) = start()
    machine.change { $0.isClosed = true }
    clock.pass(60)
    #expect(machine.isHeld)
    machine.locks = false
    machine.facts.isLocked = false
    machine.facts.unused = 1000
    clock.pass(LidRules.interval)
    #expect(machine.isHeld)
    clock.pass(LidRules.patience)
    clock.pass(LidRules.patience)
    #expect(!machine.isHeld && log.ended == .unlocked)
    clock.pass(5)
    #expect(machine.done.last == "sleep")
    withExtendedLifetime(lid) {}
  }

  @Test(arguments: [Protection.none, .watch, .unknown])
  func aLockWithoutAPasswordIsNone(protection: Protection) {
    let (lid, log) = start()
    machine.facts.protection = protection
    #expect(machine.isHeld)
    machine.change { $0.isClosed = true }
    #expect(!machine.isHeld && log.ended == .unprotected)
    machine.facts.protection = .password
    machine.facts.isClosed = false
    let (other, second) = start()
    machine.change { $0.isClosed = true }
    clock.pass(60)
    machine.facts.protection = protection
    clock.pass(LidRules.interval)
    #expect(!machine.isHeld && second.ended == .unprotected)
    withExtendedLifetime((lid, other)) {}
  }

  @Test(arguments: [(0, 10), (5, 10), (10, 10), (30, 30)])
  func aClosedMacAlwaysHasALimit(chosen: Int, least: Int) {
    let (lid, log) = start(limit: chosen)
    machine.change { $0.power?.level = 1 }
    #expect(machine.isHeld)
    machine.change { $0.power?.level = least }
    machine.change { $0.isClosed = true }
    #expect(machine.isHeld)
    machine.change { $0.power?.level = least - 1 }
    #expect(!machine.isHeld && log.ended == .battery)
    withExtendedLifetime(lid) {}
  }

  @Test func onTheChargerTheLevelDoesNotCount() {
    let (lid, _) = start()
    machine.facts.power = Power(isOnBattery: false, level: 3)
    machine.change { $0.isClosed = true }
    #expect(machine.isHeld)
    machine.change { $0.power?.isOnBattery = true }
    #expect(!machine.isHeld)
    withExtendedLifetime(lid) {}
  }

  @Test func aBatteryThatCannotBeReadIsEmpty() {
    machine.facts.power = nil
    let (lid, log) = start()
    machine.change { $0.isClosed = true }
    #expect(!machine.isHeld && log.ended == .battery)
    withExtendedLifetime(lid) {}
  }

  @Test func heatEndsItOnlyWhenClosed() {
    let (lid, log) = start()
    machine.change { $0.isHot = true }
    #expect(machine.isHeld)
    machine.change { $0.isClosed = true }
    #expect(!machine.isHeld && log.ended == .heat)
    #expect(!machine.done.contains("display off"))
    withExtendedLifetime(lid) {}
  }

  @Test func whoWorksAtAnotherDisplayIsLeftAlone() {
    machine.facts.power = Power(isOnBattery: false, level: 100)
    machine.facts.hasOutsideDisplay = true
    let (lid, _) = start()
    machine.change { $0.isClosed = true }
    machine.change { $0.isHot = true }
    #expect(machine.done == ["hold"])
    machine.change { $0.isHot = false }
    machine.change { $0.hasOutsideDisplay = false }
    clock.pass(2)
    #expect(machine.done == ["hold", "display off"])
    withExtendedLifetime(lid) {}
  }

  /// The lid was closed before, and somebody works at a display. On a charger and on battery.
  @Test(arguments: [false, true])
  func turnedOnAtAnotherDisplayNothingGoesOff(isOnBattery: Bool) {
    machine.facts.power = Power(isOnBattery: isOnBattery, level: 80)
    machine.facts.hasOutsideDisplay = true
    machine.facts.isClosed = true
    let (lid, log) = start()
    machine.change { $0.power?.level = 79 }
    clock.pass(3600)
    #expect(machine.done == ["hold"])
    #expect(log.news == [.held(getpid(), plan: 1)])
    // Switched to another input, and back again.
    machine.change { $0.hasOutsideDisplay = false }
    clock.pass(1)
    machine.change { $0.hasOutsideDisplay = true }
    clock.pass(60)
    #expect(machine.done == ["hold"])
    #expect(log.news == [.held(getpid(), plan: 1)])
    machine.change { $0.hasOutsideDisplay = false }
    #expect(machine.done == ["hold"])
    clock.pass(2)
    #expect(machine.done == ["hold", "display off"])
    withExtendedLifetime(lid) {}
  }

  @Test func onBatteryTheLimitsCountAtAnotherDisplayToo() {
    machine.facts.hasOutsideDisplay = true
    machine.facts.isClosed = true
    let (lid, log) = start()
    machine.change { $0.power?.level = 9 }
    #expect(!machine.isHeld && log.ended == .battery)
    clock.pass(5)
    #expect(machine.done.last == "sleep")
    withExtendedLifetime(lid) {}
  }

  @Test func theDeadlineCountsWithoutTheApplication() {
    let (lid, log) = start(deadline: clock.now.uptime + 60)
    machine.change { $0.isClosed = true }
    clock.pass(4)
    clock.pass(56)
    #expect(!machine.isHeld && log.ended == .time)
    withExtendedLifetime(lid) {}
  }

  /// Something else may keep the Mac awake, but not in a bag.
  @Test func aClosedMacIsPutToSleepAfterTheEnd() {
    let (lid, log) = start()
    machine.change { $0.isClosed = true }
    lid.end(.gone)
    #expect(!machine.isHeld && !log.isFinished)
    lid.end(.time)
    #expect(log.ended == .gone)
    clock.pass(5)
    #expect(machine.done.last == "sleep" && log.isFinished)
  }

  @Test func anOpenMacStaysAwakeAfterTheEnd() {
    let (lid, log) = start()
    lid.end(.gone)
    #expect(log.isFinished && machine.done == ["hold", "let go"])
    let (other, second) = start()
    machine.change { $0.isClosed = true }
    other.end(.gone)
    machine.change { $0.isClosed = false }
    clock.pass(5)
    #expect(second.isFinished && !machine.done.contains("sleep"))
  }

  /// A guard that is killed while it ends is started again, and holds again when it still finds its plan. So it says that
  /// it ended, which removes the plan, before it lets go.
  @Test func saysThatItEndedBeforeItLetsGo() {
    var isHeldWhenTold: Bool?
    let lid = LidGuard(
      plan(1), machine: machine, clock: clock,
      tell: { if case .ended = $0 { isHeldWhenTold = machine.isHeld } }, finish: { _ in })
    lid.start()
    lid.end(.stopped)
    #expect(isHeldWhenTold == true && !machine.isHeld)
  }

  @Test func nothingHoldsItAgainAfterTheEnd() {
    let (lid, _) = start()
    machine.change { $0.isClosed = true }
    lid.end(.gone)
    machine.change { $0.isLocked = false }
    #expect(!machine.isHeld)
  }

  @Test func aLidThatIsNotTakenBackIsNoGoodEnd() {
    let (lid, log) = start()
    machine.refuses = true
    lid.end(.gone)
    #expect(log.isFinished && !log.isLetGo)
    machine.refuses = false
    let (other, second) = start()
    other.end(.gone)
    #expect(second.isFinished && second.isLetGo)
  }

  @Test func saysWhenMacOSRefusesOrSleepsAnyway() {
    let (lid, log) = start()
    machine.fellAsleep()
    #expect(log.news.last == .slept)
    machine.refuses = true
    machine.change { $0.isClosed = true }
    #expect(log.ended == .refused)
    let (other, second) = start()
    #expect(second.news == [.ended(.refused, plan: 1)])
    withExtendedLifetime((lid, other)) {}
  }

  /// launchd starts a new guard after both were killed. The application is gone before it begins.
  @Test func aGuardThatComesTooLateHoldsNothing() {
    machine.facts.isClosed = true
    var isFinished = false
    let lid = LidGuard(
      plan(1), machine: machine, clock: clock, tell: { _ in },
      finish: { isFinished = $0 })
    lid.end(.gone)
    lid.start()
    #expect(!machine.isHeld)
    clock.pass(5)
    #expect(machine.done.last == "sleep" && !machine.isHeld && isFinished)
  }

  /// The list of displays may follow the lid a moment later, and nothing tells of it.
  @Test func looksAgainAMomentLater() {
    machine.facts.power = Power(isOnBattery: false, level: 100)
    machine.facts.hasOutsideDisplay = true
    let (lid, _) = start()
    machine.change { $0.isClosed = true }
    machine.facts.hasOutsideDisplay = false
    #expect(!machine.done.contains("display off"))
    clock.pass(2)
    clock.pass(2)
    #expect(machine.done.contains("display off"))
    withExtendedLifetime(lid) {}
  }

  @Test func followsAnotherPlanWithoutLettingGo() {
    let (lid, log) = start(deadline: clock.now.uptime + 60)
    machine.change { $0.isClosed = true }
    lid.follow(plan(2, limit: 30, deadline: clock.now.uptime + 900))
    #expect(log.news.last == .held(getpid(), plan: 2))
    clock.pass(60)
    #expect(machine.isHeld && machine.done == ["hold", "display off"])
    machine.change { $0.power?.level = 29 }
    #expect(!machine.isHeld && log.ended == .battery)
  }

  @Test func aPlanThatIsOverEndsIt() {
    let (lid, log) = start()
    lid.follow(plan(2, deadline: clock.now.uptime - 1))
    #expect(!machine.isHeld && log.ended == .time)
  }

  /// In the seconds before it puts a closed Mac to sleep.
  @Test func beginsAgainWhenItIsWantedAgain() {
    let (lid, log) = start(deadline: clock.now.uptime + 60)
    machine.change { $0.isClosed = true }
    clock.pass(60)
    #expect(!machine.isHeld && log.ended == .time && !log.isFinished)
    lid.follow(plan(2))
    #expect(machine.isHeld && log.news.contains(.held(getpid(), plan: 2)))
    clock.pass(3600)
    #expect(machine.isHeld && !machine.done.contains("sleep") && !log.isFinished)
    #expect(machine.done == ["hold", "display off", "let go", "hold", "display off"])
  }

  @Test(arguments: [LidEnd.stopped, .gone])
  func oneThatHasToGoDoesNotBeginAgain(reason: LidEnd) {
    let (lid, log) = start()
    machine.change { $0.isClosed = true }
    lid.end(reason)
    lid.follow(plan(2))
    #expect(!machine.isHeld)
    clock.pass(5)
    #expect(log.isFinished && machine.done.last == "sleep")
    lid.follow(plan(3))
    #expect(!machine.isHeld)
  }

  @Test func turnsTheDisplayOffWhenItWasLockedBefore() {
    machine.facts.isLocked = true
    let (lid, _) = start()
    machine.change { $0.isClosed = true }
    clock.pass(120)
    #expect(machine.done == ["hold", "display off"])
    withExtendedLifetime(lid) {}
  }

  /// Another program turned the one switch of the kernel.
  @Test func holdsAgainWithinAMinute() {
    let (lid, _) = start()
    _ = machine.hold(false)
    clock.pass(60)
    #expect(machine.isHeld)
    withExtendedLifetime(lid) {}
  }

  @Test func readsOnlyPlansThatMakeSense() {
    #expect(plan(1).isValid)
    #expect(!plan(1, limit: 101).isValid && !plan(1, limit: -1).isValid)
    #expect(!plan(1, deadline: .infinity).isValid && !plan(1, deadline: .nan).isValid)
    #expect(!LidPlan(number: 1, application: 0, program: "/a", limit: 10, deadline: nil).isValid)
    #expect(!LidPlan(number: 1, application: 1, program: "a", limit: 10, deadline: nil).isValid)
  }
}
