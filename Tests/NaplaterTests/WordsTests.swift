import Foundation
import NaplaterCore
import Testing

struct WordsTests {
  @Test func shortensAndCleansNames() {
    #expect("a\u{202e}b\nc\u{0}\u{1b}[31m".shown == "abc[31m")
    #expect(" two   words ".shown == "two words")
    #expect(String(repeating: "x", count: 500).shown.count == 48)
  }

  @Test func namesTheDayOfWhatIsOld() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(Words.since(now, now: now) == "since \(Words.time(now))")
    #expect(Words.since(now - 200_000, now: now).count > Words.since(now, now: now).count)
  }

  @Test(arguments: [
    (0.0, "<1m"), (59, "<1m"), (60, "1m"), (61, "2m"), (3540, "59m"), (3541, "1h"), (3600, "1h"),
    (3601, "1h 1m"), (6120, "1h 42m"), (28_800, "8h"),
  ])
  func countsDown(seconds: TimeInterval, text: String) {
    #expect(Words.countdown(seconds) == text)
  }

  @Test func changesWhenItSays() {
    for seconds in stride(from: 61.0, through: 7300, by: 7) {
      let next = Words.nextChange(seconds)
      #expect(Words.countdown(seconds - next + 0.5) == Words.countdown(seconds))
      #expect(Words.countdown(seconds - next - 0.5) != Words.countdown(seconds))
    }
  }

  @Test func namesLengths() {
    #expect(
      Length.choices.map(Words.length) == [
        "15 Minutes", "30 Minutes", "1 Hour", "2 Hours", "3 Hours", "4 Hours", "6 Hours", "8 Hours",
      ])
    #expect(Words.length(.endless) == "Without End")
  }
}

@MainActor
struct PreferencesTests {
  @Test func keepsEverything() {
    let storage = FakeStorage()
    let store = PreferencesStore(defaults: storage)
    var changes = 0
    store.changed = { changes += 1 }
    let change = { (value: inout Preferences) in
      value.scope = .display
      value.clickMinutes = 30
      value.showsCountdown = false
      value.shortcut = Shortcut(keyCode: 45, character: "n", modifiers: [.command, .control])
      value.batteryLimit = 0
      value.triggers.onAdapter = true
      value.triggers.onBattery = true
      value.triggers.schedules = [Schedule(days: [1, 7], start: 1320, end: 120)]
      value.triggers.programs = [ProgramChoice(id: "a.b", name: "B")]
    }
    store.update(change)
    store.update(change)
    #expect(changes == 2)
    #expect(PreferencesStore(defaults: storage).current == store.current)
  }

  @Test(arguments: ["", "everything", "\u{0}"])
  func fallsBackOnNonsense(value: String) {
    let storage = FakeStorage()
    storage.values["scope"] = value
    #expect(PreferencesStore(defaults: storage).current == Preferences())
    let keys = [
      "scope", "clickMinutes", "showsCountdown", "shortcut", "schedules", "onAdapter", "onBattery",
      "programs", "batteryLimit",
    ]
    for wrong in [value, -7, 1_000_000, Data([1, 2, 3]), [value: value]] as [Any] {
      storage.values = Dictionary(uniqueKeysWithValues: keys.map { ($0, wrong) })
      #expect(PreferencesStore(defaults: storage).current == Preferences())
    }
  }
}
