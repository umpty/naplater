package import NaplaterCore

/// Connects the parts, and says what the menu bar shows.
@MainActor
package final class Application {
  package struct Look: Equatable {
    package let face: Face
    package let title: String

    package init(face: Face, title: String) {
      self.face = face
      self.title = title
    }
  }

  package let keeper: Keeper
  package let menu: MainMenu
  package var lookChanged: (Look) -> Void = { _ in }
  private let store: PreferencesStore
  private var ticking: Task<Void, Never>?

  package init(
    assertions: any Assertions, clock: any Clock, defaults: any PreferencesStorage
  ) {
    store = PreferencesStore(defaults: defaults)
    keeper = Keeper(assertions: assertions, clock: clock, scope: store.current.scope)
    menu = MainMenu(keeper: keeper, store: store)
    keeper.changed = { [weak self] in self?.show() }
    store.changed = { [weak self] in
      guard let self else { return }
      keeper.scope = store.current.scope
    }
  }

  package var look: Look {
    let isOn = keeper.state != .off
    return Look(
      face: isOn ? .awake : .asleep, title: keeper.timeLeft.map(Words.countdown) ?? "")
  }

  /// Shows the look of this moment, and again when the time that is left reads differently.
  private func show() {
    ticking?.cancel()
    lookChanged(look)
    guard let left = keeper.timeLeft else { return }
    ticking = Task { [weak self] in
      try? await Task.sleep(for: .seconds(Words.nextChange(left)))
      if !Task.isCancelled { self?.show() }
    }
  }
}
