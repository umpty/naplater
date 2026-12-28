package import AppKit
package import NaplaterCore

/// The menu behind the icon. Its first line switches, and says how things are.
@MainActor
package final class MainMenu: NSObject, NSMenuDelegate {
  private static let refreshInterval = Duration.seconds(1)
  private static let hours = 12

  package let menu = NSMenu()
  package var showSettings: () -> Void = {}
  package var showUntil: () -> Void = {}
  private let keeper: Keeper
  private let store: PreferencesStore
  private let programs: any Programs
  private let power = NSMenuItem()
  private let lid = NSMenuItem()
  private let others = NSMenuItem.sectionHeader(title: "Also Keeping Awake")
  private var holders: [Holder]?
  private var holderItems: [NSMenuItem] = []
  private var following: Task<Void, Never>?
  private var showsOn = false

  package init(keeper: Keeper, store: PreferencesStore, programs: any Programs) {
    self.keeper = keeper
    self.store = store
    self.programs = programs
    super.init()
    menu.autoenablesItems = false
    menu.delegate = self
    build()
  }

  package func menuNeedsUpdate(_ menu: NSMenu) { if menu === self.menu { build() } }

  /// macOS does not tell when its list changes, so it is read again for as long as somebody looks at it.
  package func menuWillOpen(_ menu: NSMenu) {
    guard menu === self.menu else { return }
    keeper.askAboutLock()
    following = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: Self.refreshInterval)
        self?.follow()
      }
    }
  }

  package func menuDidClose(_ menu: NSMenu) {
    guard menu === self.menu else { return }
    following?.cancel()
    following = nil
  }

  package func follow() {
    keeper.settle()
    showState()
    showHolders()
  }

  private func build() {
    menu.removeAllItems()
    power.target = self
    power.action = #selector(switchPower)
    power.keyEquivalent = store.current.shortcut?.character ?? ""
    power.keyEquivalentModifierMask = store.current.shortcut?.modifiers.flags ?? []
    menu.addItem(power)
    showState()

    menu.addItem(.separator())
    menu.addItem(.sectionHeader(title: "Keep Awake For"))
    for length in Length.choices + [.endless] { menu.addItem(item(Words.length(length), length)) }
    menu.addItem(submenu("Until", untilItems()))
    menu.addItem(submenu("Until Quit", programItems()))

    menu.addItem(.separator())
    menu.addItem(.sectionHeader(title: "Keep Awake"))
    for scope in Scope.allCases {
      let item = item(scope.label, #selector(chooseScope))
      item.representedObject = scope
      item.state = scope == store.current.scope ? .on : .off
      menu.addItem(item)
    }
    if keeper.hasLid {
      lid.title = "With Lid Closed"
      lid.target = self
      lid.action = #selector(switchLid)
      menu.addItem(lid)
    }

    menu.addItem(.separator())
    menu.addItem(others)
    holderItems = []
    showHolders()

    menu.addItem(.separator())
    let settings = item("Settings…", #selector(settingsItem))
    settings.keyEquivalent = ","
    menu.addItem(settings)
    // With the action of the system macOS 26 adds a symbol, and this line would stand apart from the others.
    let quit = item("Quit naplater", #selector(quitItem))
    quit.keyEquivalent = "q"
    menu.addItem(quit)
  }

  private func showState() {
    let isOn = keeper.state != .off && keeper.state != .low
    showsOn = isOn
    power.title = isOn ? "Turn Off" : "Turn On"
    power.subtitle = Words.state(of: keeper)
    lid.state = keeper.lid.isWanted ? .on : .off
    lid.subtitle = Words.lid(keeper.lid)
  }

  private func untilItems() -> [NSMenuItem] {
    let now = keeper.date
    let calendar = Calendar.autoupdatingCurrent
    var hour = calendar.dateInterval(of: .hour, for: now)?.end ?? now
    var items: [NSMenuItem] = []
    for _ in 0..<Self.hours {
      items.append(item(Words.time(hour), .until(hour)))
      hour = calendar.date(byAdding: .hour, value: 1, to: hour) ?? hour
    }
    return items + [.separator(), item("Other…", #selector(untilItem))]
  }

  private func programItems() -> [NSMenuItem] {
    programs.open.compactMap { program in
      guard let process = program.process else { return nil }
      let name = program.choice.name
      let item = item(name.shown, .program(Program(process: process, name: name)))
      item.image = program.icon.map(Self.small)
      return item
    }
  }

  private func showHolders() {
    let now = keeper.others(owner: programs.owner)
    guard now != holders || holderItems.isEmpty else { return }
    holders = now
    for item in holderItems { menu.removeItem(item) }
    holderItems =
      now.map { $0.isEmpty ? [note("Nothing")] : $0.map(holderItem) }
      ?? [note("No answer from macOS")]
    let place = menu.index(of: others) + 1
    for (offset, item) in holderItems.enumerated() { menu.insertItem(item, at: place + offset) }
  }

  private func holderItem(_ holder: Holder) -> NSMenuItem {
    let item = item(holder.name, #selector(showProgram))
    item.representedObject = holder.bundle
    item.subtitle = Words.holder(holder, now: keeper.date)
    item.image =
      holder.bundle.flatMap(programs.icon(at:)).map(Self.small)
      ?? NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
    return item
  }

  private static func small(_ image: NSImage) -> NSImage {
    let small = image.copy() as? NSImage ?? image
    small.size = NSSize(width: Theme.Size.small, height: Theme.Size.small)
    return small
  }

  private func note(_ text: String) -> NSMenuItem {
    let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
    item.isEnabled = false
    return item
  }

  private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    let submenu = NSMenu()
    submenu.autoenablesItems = false
    submenu.items = items
    item.submenu = submenu
    item.isEnabled = !items.isEmpty
    return item
  }

  private func item(_ title: String, _ length: Length) -> NSMenuItem {
    let item = item(title, #selector(choose))
    item.representedObject = length
    return item
  }

  private func item(_ title: String, _ action: Selector) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    return item
  }

  /// What the line says is what a click does, also when the state changed while the menu was open.
  @objc private func switchPower() {
    if showsOn { keeper.turnOff() } else { keeper.turnOn(store.current.onLength) }
  }

  @objc private func choose(_ sender: NSMenuItem) {
    if let length = sender.representedObject as? Length { keeper.turnOn(length) }
  }

  @objc private func chooseScope(_ sender: NSMenuItem) {
    if let scope = sender.representedObject as? Scope { store.update { $0.scope = scope } }
  }

  @objc private func switchLid() {
    if keeper.lid.isWanted { keeper.turnOffLid() } else { keeper.turnOnWithLid() }
  }

  @objc private func showProgram(_ sender: NSMenuItem) {
    if let bundle = sender.representedObject as? String { programs.show(bundle) }
  }

  @objc private func untilItem() { showUntil() }

  @objc private func settingsItem() { showSettings() }

  @objc private func quitItem() { NSApp.terminate(nil) }
}

/// The menus that belong to the windows. Nobody sees them, but their keys work.
@MainActor
package enum WindowMenus {
  package static func make() -> NSMenu {
    let application = NSMenu()
    application.addItem(
      withTitle: "Quit naplater", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    let window = NSMenu(title: "Window")
    window.addItem(
      withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
    let menu = NSMenu()
    for submenu in [application, window] {
      let item = NSMenuItem()
      item.submenu = submenu
      menu.addItem(item)
    }
    return menu
  }
}
