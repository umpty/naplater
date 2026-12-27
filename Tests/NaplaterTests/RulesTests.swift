import Foundation
import NaplaterCore
import Testing

struct RulesTests {
  private static let start = Moment(date: Date(timeIntervalSince1970: 1_800_000_000), uptime: 0)
  private static let office = Triggers.Active(
    name: .program("office"), words: "While Office runs")
  private static let evening = Triggers.Active(
    name: .adapter, words: "On power adapter")

  private func facts(
    _ active: [Triggers.Active] = [], after seconds: TimeInterval = 0, isLow: Bool = false
  ) -> Rules.Facts {
    let now = Moment(date: Self.start.date + seconds, uptime: seconds)
    return Rules.Facts(now: now, active: active, isLow: isLow)
  }

  @Test func aTriggerNeverEndsWhatTheUserTurnedOn() {
    var rules = Rules()
    rules.turnOn(until: .never, facts())
    #expect(rules.decide(facts([Self.office])) == .on(.never, nil))
    #expect(rules.decide(facts()) == .on(.never, nil))
  }

  @Test func offEndsATriggerUntilItComesBack() {
    var rules = Rules()
    #expect(rules.decide(facts([Self.office])) == .on(.never, Self.office.words))
    rules.turnOff(facts([Self.office]))
    #expect(rules.decide(facts([Self.office])) == .off)
    #expect(rules.decide(facts([Self.office, Self.evening])) == .on(.never, Self.evening.words))
    #expect(rules.decide(facts()) == .off)
    #expect(rules.decide(facts([Self.office])) == .on(.never, Self.office.words))
  }

  @Test func anEndChosenDuringATriggerIsTheEnd() {
    var rules = Rules()
    _ = rules.decide(facts([Self.office]))
    rules.turnOn(until: .uptime(900), facts([Self.office]))
    #expect(rules.decide(facts([Self.office], after: 899)) == .on(.uptime(900), nil))
    #expect(rules.decide(facts([Self.office], after: 900)) == .off)
  }

  @Test func aTriggerThatComesLaterGoesOnAfterTheEnd() {
    var rules = Rules()
    rules.turnOn(until: .uptime(900), facts())
    #expect(rules.decide(facts([Self.office], after: 100)) == .on(.uptime(900), nil))
    #expect(rules.decide(facts([Self.office], after: 900)) == .on(.never, Self.office.words))
  }

  @Test func theLongestTriggerIsNamed() {
    var rules = Rules()
    let end = Self.start.date + 60
    let schedule = Triggers.Active(name: .battery, words: "Schedule", end: end)
    #expect(rules.decide(facts([schedule])) == .on(.date(end), "Schedule"))
    #expect(rules.decide(facts([Self.office, schedule])) == .on(.never, Self.office.words))
  }

  @Test func aLowBatteryEndsBoth() {
    var rules = Rules()
    #expect(rules.decide(facts(isLow: true)) == .off)
    #expect(rules.decide(facts([Self.office], isLow: true)) == .low)
    #expect(rules.decide(facts([Self.office])) == .on(.never, Self.office.words))
    rules.turnOn(until: .never, facts())
    #expect(rules.decide(facts(isLow: true)) == .low)
    #expect(rules.decide(facts()) == .off)
  }

  @Test func theUserMayTurnItOnWithALowBattery() {
    var rules = Rules()
    rules.turnOn(until: .never, facts(isLow: true))
    #expect(rules.decide(facts(isLow: true)) == .on(.never, nil))
    #expect(rules.decide(facts()) == .on(.never, nil))
    #expect(rules.decide(facts(isLow: true)) == .low)
  }

  @Test func onlyItsOwnProcessEndsIt() {
    var rules = Rules()
    let end = End.program(Program(process: 5, name: "make"))
    rules.turnOn(until: end, facts())
    rules.ended(process: 6)
    #expect(rules.decide(facts()) == .on(end, nil))
    rules.ended(process: 5)
    #expect(rules.decide(facts()) == .off)
  }
}
