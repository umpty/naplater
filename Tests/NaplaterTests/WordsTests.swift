import Foundation
import NaplaterCore
import Testing

struct WordsTests {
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
  @Test func keepsTheScope() {
    let storage = FakeStorage()
    let store = PreferencesStore(defaults: storage)
    var changes = 0
    store.changed = { changes += 1 }
    store.update { $0.scope = .display }
    store.update { $0.scope = .display }
    #expect(changes == 1)
    #expect(PreferencesStore(defaults: storage).current.scope == .display)
  }

  @Test(arguments: ["", "everything", "\u{0}"])
  func fallsBackOnNonsense(value: String) {
    let storage = FakeStorage()
    storage.values["scope"] = value
    #expect(PreferencesStore(defaults: storage).current == Preferences())
    storage.values["scope"] = 7
    #expect(PreferencesStore(defaults: storage).current == Preferences())
  }
}
