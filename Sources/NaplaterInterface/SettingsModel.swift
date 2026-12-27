import Foundation
package import NaplaterCore
package import Observation
package import SwiftUI

@MainActor
@Observable
package final class SettingsModel {
  package private(set) var preferences: Preferences
  package private(set) var refusal: String?
  package private(set) var opensAtLogin: Bool
  package private(set) var loginProblem: String?
  package private(set) var hasBattery: Bool
  @ObservationIgnored let key: GlobalKey
  @ObservationIgnored let character: (UInt16) -> String?
  @ObservationIgnored let programs: any Programs
  @ObservationIgnored private let readsBattery: () -> Bool
  @ObservationIgnored private let store: PreferencesStore
  @ObservationIgnored private let login: any LoginItem

  package init(
    store: PreferencesStore, key: GlobalKey, login: any LoginItem, programs: any Programs,
    hasBattery: @escaping () -> Bool, character: @escaping (UInt16) -> String?
  ) {
    self.store = store
    self.key = key
    self.login = login
    self.programs = programs
    self.character = character
    readsBattery = hasBattery
    self.hasBattery = hasBattery()
    preferences = store.current
    opensAtLogin = login.isEnabled
  }

  /// Reads again what can change elsewhere.
  package func refresh() {
    preferences = store.current
    opensAtLogin = login.isEnabled
    hasBattery = readsBattery()
    refusal = nil
  }

  package func update(_ change: (inout Preferences) -> Void) {
    store.update(change)
    preferences = store.current
  }

  package func binding<Value>(_ path: WritableKeyPath<Preferences, Value>) -> Binding<Value> {
    Binding {
      self.preferences[keyPath: path]
    } set: { value in
      self.update { $0[keyPath: path] = value }
    }
  }

  package func setShortcut(_ shortcut: Shortcut?) {
    refusal = nil
    if let shortcut, let problem = key.set(shortcut) {
      refuse(shortcut, because: problem)
    } else if shortcut == nil {
      _ = key.set(nil)
    }
    preferences = store.current
  }

  package func refuse(_ shortcut: Shortcut, because problem: ShortcutProblem) {
    refusal =
      "\(shortcut.label) \(problem.label.prefix(1).lowercased() + problem.label.dropFirst())"
  }

  /// Why the shortcut does not work, or why the one just typed was not taken.
  package var shortcutProblem: String? { refusal ?? key.problem?.label }

  /// The switch shows what macOS says after it, whatever the call answered.
  package func setOpensAtLogin(_ isOn: Bool) {
    try? login.setEnabled(isOn)
    opensAtLogin = login.isEnabled
    loginProblem =
      if opensAtLogin == isOn { nil } else if login.needsApproval {
        "Switched off in Login Items"
      } else { "Refused by macOS" }
  }

  package func openLoginItems() { login.openSettings() }

  package func addSchedule() {
    let working = Set(2...6)
    update {
      $0.triggers.schedules.append(Schedule(days: working, start: 9 * 60, end: 17 * 60))
    }
  }

  package func remove(_ schedule: Schedule) {
    update { $0.triggers.schedules.removeAll { $0.id == schedule.id } }
  }

  package func change(_ schedule: Schedule, _ change: (inout Schedule) -> Void) {
    update {
      guard let place = $0.triggers.schedules.firstIndex(where: { $0.id == schedule.id }) else {
        return
      }
      change(&$0.triggers.schedules[place])
    }
  }

  package func add(_ program: ProgramChoice) {
    update {
      if !$0.triggers.programs.contains(where: { $0.id == program.id }) {
        $0.triggers.programs.append(program)
      }
    }
  }

  package func remove(_ program: ProgramChoice) {
    update { $0.triggers.programs.removeAll { $0.id == program.id } }
  }

  package func addOther() async { if let program = await programs.choose() { add(program) } }
}
