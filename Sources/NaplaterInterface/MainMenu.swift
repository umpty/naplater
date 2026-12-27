package import AppKit
package import NaplaterCore

/// The menu behind the icon. Its first line switches, and says how things are.
@MainActor
package final class MainMenu: NSObject, NSMenuDelegate {
  package let menu = NSMenu()
  package var closed: () -> Void = {}
  private let keeper: Keeper
  private let store: PreferencesStore
  private let power = NSMenuItem()
  private var ticking: Task<Void, Never>?

  package init(keeper: Keeper, store: PreferencesStore) {
    self.keeper = keeper
    self.store = store
    super.init()
    menu.autoenablesItems = false
    menu.delegate = self
    build()
  }

  package func menuNeedsUpdate(_ menu: NSMenu) { if menu === self.menu { build() } }

  /// The time that is left goes on while the menu is open.
  package func menuWillOpen(_ menu: NSMenu) {
    ticking = Task { [weak self] in
      while !Task.isCancelled, let left = self?.keeper.timeLeft {
        try? await Task.sleep(for: .seconds(Words.nextChange(left)))
        self?.refresh()
      }
    }
  }

  package func menuDidClose(_ menu: NSMenu) {
    ticking?.cancel()
    ticking = nil
    closed()
  }

  private func build() {
    menu.removeAllItems()
    power.target = self
    power.action = #selector(switchPower)
    menu.addItem(power)
    refresh()
    menu.addItem(.separator())
    menu.addItem(.sectionHeader(title: "Keep Awake For"))
    for length in Length.choices + [.endless] {
      let item = item(Words.length(length), #selector(choose))
      item.representedObject = length
      menu.addItem(item)
    }
    menu.addItem(.separator())
    menu.addItem(.sectionHeader(title: "Keep Awake"))
    for scope in Scope.allCases {
      let item = item(scope.label, #selector(chooseScope))
      item.representedObject = scope
      item.state = scope == store.current.scope ? .on : .off
      menu.addItem(item)
    }
    menu.addItem(.separator())
    let quit = item("Quit Naplater", #selector(NSApplication.terminate))
    quit.target = nil
    quit.keyEquivalent = "q"
    menu.addItem(quit)
  }

  private func refresh() {
    power.title = keeper.state == .off ? "Turn On" : "Turn Off"
    power.subtitle = Words.state(of: keeper)
  }

  private func item(_ title: String, _ action: Selector) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    return item
  }

  @objc private func switchPower() { keeper.toggle() }

  @objc private func choose(_ sender: NSMenuItem) {
    if let length = sender.representedObject as? Length { keeper.turnOn(length) }
  }

  @objc private func chooseScope(_ sender: NSMenuItem) {
    if let scope = sender.representedObject as? Scope { store.update { $0.scope = scope } }
  }
}

extension Keeper {
  package func toggle() {
    if state == .off { turnOn(.endless) } else { turnOff() }
  }
}

extension Words {
  /// How things are, in one line.
  @MainActor
  package static func state(of keeper: Keeper) -> String? {
    switch keeper.state {
    case .off: return nil
    case .unconfirmed: return "Not confirmed by macOS"
    case .awake:
      guard let left = keeper.timeLeft, let end = keeper.endDate else { return "Awake" }
      return "Until \(end.formatted(date: .omitted, time: .shortened)), \(countdown(left)) left"
    }
  }
}
