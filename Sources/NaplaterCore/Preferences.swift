import Foundation

/// Where preferences are kept. For the application these are the defaults of the user.
@MainActor
package protocol PreferencesStorage: AnyObject {
  func object(forKey key: String) -> Any?
  func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: PreferencesStorage {}

package struct Preferences: Sendable, Equatable {
  package var scope = Scope.macAndDisplay
  package init() {}
}

/// Keeps each preference under its own key, so that one that cannot be read does not take the others with it.
@MainActor
package final class PreferencesStore {
  private enum Key {
    static let scope = "scope"
  }

  private let defaults: any PreferencesStorage
  package var changed: () -> Void = {}
  package private(set) var current: Preferences

  package init(defaults: any PreferencesStorage) {
    self.defaults = defaults
    current = Preferences()
    if let scope = (defaults.object(forKey: Key.scope) as? String).flatMap(Scope.init) {
      current.scope = scope
    }
  }

  package func update(_ change: (inout Preferences) -> Void) {
    var next = current
    change(&next)
    guard next != current else { return }
    current = next
    defaults.set(next.scope.rawValue, forKey: Key.scope)
    changed()
  }
}
