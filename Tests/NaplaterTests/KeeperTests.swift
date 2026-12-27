import Foundation
import NaplaterCore
import Testing

@MainActor
struct KeeperTests {
  let assertions = FakeAssertions()
  let clock = FakeClock()

  func keeper(_ scope: Scope = .macAndDisplay) -> Keeper {
    Keeper(assertions: assertions, clock: clock, scope: scope)
  }

  @Test func holdsWhatTheScopeNames() {
    for scope in Scope.allCases {
      let keeper = keeper(scope)
      keeper.turnOn(.endless)
      #expect(keeper.state == .awake(.never))
      #expect(assertions.kinds == Set(scope.kinds.map(\.rawValue)))
      #expect(assertions.limits == [nil])
      keeper.turnOff()
      #expect(keeper.state == .off)
      #expect(assertions.entries.isEmpty)
    }
  }

  @Test func givesTheSystemTheSameLimit() {
    let keeper = keeper()
    keeper.turnOn(.seconds(900))
    #expect(assertions.limits == [900])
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
    #expect(assertions.limits == [3600])
  }

  @Test func aTimeFollowsAChangedClock() {
    let keeper = keeper()
    keeper.turnOn(.until(clock.now.date + 7200))
    clock.set(ahead: 3600)
    keeper.settle()
    #expect(keeper.timeLeft == 3600)
    #expect(assertions.limits == [3600])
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
    keeper.scope = .display
    keeper.scope = .mac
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
    #expect(keeper.state == .awake(.never))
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

  @Test func saysSoWhenTheSystemDoesNotAnswer() {
    let keeper = keeper()
    assertions.answers = false
    keeper.turnOn(.endless)
    #expect(keeper.state == .unconfirmed)
  }
}
