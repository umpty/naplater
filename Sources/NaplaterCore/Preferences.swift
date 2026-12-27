package import Foundation

/// Where preferences are kept. For the application these are the defaults of the user.
@MainActor
package protocol PreferencesStorage: AnyObject {
  func object(forKey key: String) -> Any?
  func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: PreferencesStorage {}

package struct Preferences: Sendable, Equatable {
  package var scope = Scope.macAndDisplay
  /// How many minutes a click lasts. Zero is no end.
  package var clickMinutes = 0
  package var showsCountdown = true
  package var shortcut: Shortcut?
  package var triggers = Triggers()
  /// In percent. Zero is no limit.
  package var batteryLimit = 10

  package static let clickChoices = [0, 15, 30, 60, 120, 240, 480]
  package static let batteryLimits = [0, 5, 10, 20, 30, 40, 50]
  package static let longestClick = 24 * 60

  package var clickLength: Length { clickMinutes == 0 ? .endless : .seconds(clickMinutes * 60) }

  package init() {}
}

/// Keeps each preference under its own key, so that one that cannot be read does not take the others with it.
@MainActor
package final class PreferencesStore {
  private enum Key {
    static let scope = "scope"
    static let clickMinutes = "clickMinutes"
    static let showsCountdown = "showsCountdown"
    static let shortcut = "shortcut"
    static let schedules = "schedules"
    static let onAdapter = "onAdapter"
    static let onBattery = "onBattery"
    static let programs = "programs"
    static let batteryLimit = "batteryLimit"
  }

  private let defaults: any PreferencesStorage
  package var changed: () -> Void = {}
  package private(set) var current: Preferences

  package init(defaults: any PreferencesStorage) {
    self.defaults = defaults
    current = Self.read(defaults)
  }

  package func update(_ change: (inout Preferences) -> Void) {
    var next = current
    change(&next)
    guard next != current else { return }
    current = next
    write(next)
    changed()
  }

  private static func read(_ defaults: any PreferencesStorage) -> Preferences {
    var result = Preferences()
    func number(_ key: String, _ range: ClosedRange<Int>) -> Int? {
      (defaults.object(forKey: key) as? Int).flatMap { range.contains($0) ? $0 : nil }
    }
    func isOn(_ key: String, _ standard: Bool) -> Bool {
      defaults.object(forKey: key) as? Bool ?? standard
    }
    func value<Value: Decodable>(_ key: String, _ type: Value.Type) -> Value? {
      (defaults.object(forKey: key) as? Data).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
    if let scope = (defaults.object(forKey: Key.scope) as? String).flatMap(Scope.init) {
      result.scope = scope
    }
    result.clickMinutes =
      number(Key.clickMinutes, 0...Preferences.longestClick) ?? result.clickMinutes
    result.showsCountdown = isOn(Key.showsCountdown, result.showsCountdown)
    result.shortcut = value(Key.shortcut, Shortcut.self).flatMap { $0.isUsable ? $0 : nil }
    result.triggers.schedules = (value(Key.schedules, [Schedule].self) ?? []).filter(\.isValid)
    result.triggers.onAdapter = isOn(Key.onAdapter, false)
    result.triggers.onBattery = isOn(Key.onBattery, false)
    result.triggers.programs = value(Key.programs, [ProgramChoice].self) ?? []
    result.batteryLimit = number(Key.batteryLimit, 0...100) ?? result.batteryLimit
    return result
  }

  private func write(_ value: Preferences) {
    func data(_ value: some Encodable) -> Data? { try? JSONEncoder().encode(value) }
    defaults.set(value.scope.rawValue, forKey: Key.scope)
    defaults.set(value.clickMinutes, forKey: Key.clickMinutes)
    defaults.set(value.showsCountdown, forKey: Key.showsCountdown)
    defaults.set(value.shortcut.flatMap(data), forKey: Key.shortcut)
    defaults.set(data(value.triggers.schedules), forKey: Key.schedules)
    defaults.set(value.triggers.onAdapter, forKey: Key.onAdapter)
    defaults.set(value.triggers.onBattery, forKey: Key.onBattery)
    defaults.set(data(value.triggers.programs), forKey: Key.programs)
    defaults.set(value.batteryLimit, forKey: Key.batteryLimit)
  }
}
