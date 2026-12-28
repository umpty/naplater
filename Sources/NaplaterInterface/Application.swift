import AppKit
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
  package let settings: SettingsModel
  package var lookChanged: (Look) -> Void = { _ in }
  private let host: Host
  private let key: GlobalKey
  private let store: PreferencesStore
  private var settingsWindow: SettingsWindow?
  private var untilWindow: UntilWindow?
  private var ticking: Task<Void, Never>?

  package init(_ host: Host) {
    self.host = host
    store = PreferencesStore(defaults: host.defaults)
    keeper = Keeper(
      assertions: host.assertions, clock: host.clock, around: host.around, lidJob: host.lidJob,
      store: store)
    menu = MainMenu(keeper: keeper, store: store, programs: host.programs)
    key = GlobalKey(hotKeys: host.hotKeys, store: store)
    settings = SettingsModel(
      store: store, key: key, login: host.login, programs: host.programs,
      hasBattery: { [around = host.around] in around.power != nil }, character: host.character)
    keeper.changed = { [weak self] in self?.show() }
    key.pressed = { [weak self] in self?.keeper.toggle() }
    menu.showSettings = { [weak self] in self?.showSettings() }
    menu.showUntil = { [weak self] in self?.showUntil() }
    store.changed = { [weak self] in
      self?.keeper.settle()
      self?.show()
    }
  }

  package func start() {
    keeper.letGoOfLid()
    key.register()
    keeper.settle()
    show()
  }

  /// Does what the command asks, and says what became of it.
  package func answer(_ request: Request) -> Report {
    var problem: String?
    switch request.wish {
    case .report: keeper.settle()
    case .off: keeper.turnOff()
    case .lidNews(let news): keeper.hear(news)
    case .on, .seconds, .until, .process:
      switch length(request.wish) {
      case .failure(let refusal): problem = refusal.text
      case .success where request.withLid && !keeper.hasLid: problem = "This Mac has no lid"
      case .success(let length):
        if request.withLid { keeper.turnOnWithLid(length) } else { keeper.turnOn(length) }
      }
    }
    // The setting can change at any time, and a report must not promise what it was.
    if problem == nil, request.asksForLock { keeper.askAboutLock() }
    return Report(keeper, scope: store.current.scope, problem: problem)
  }

  /// The report again when the setting was read, and nothing while it is not.
  package func settled() -> Report? {
    keeper.lid.isChecking ? nil : Report(keeper, scope: store.current.scope)
  }

  private struct Refusal: Error { let text: String }

  private func length(_ wish: Request.Wish) -> Result<Length, Refusal> {
    switch wish {
    case .seconds(let count):
      guard 1...Command.longest ~= count else {
        return .failure(Refusal(text: "This is no length"))
      }
      return .success(.seconds(count))
    case .until(let date):
      guard 0...TimeInterval(Command.longest) ~= date.timeIntervalSince(keeper.date) else {
        return .failure(Refusal(text: "This is no time of the next year"))
      }
      return .success(.until(date))
    case .process(let process):
      guard let owner = host.programs.owner(of: process) else {
        return .failure(Refusal(text: "There is no process \(process)"))
      }
      return .success(.program(Program(process: process, name: owner.name)))
    case .on, .report, .off, .lidNews: return .success(store.current.onLength)
    }
  }

  private func showSettings() {
    settings.refresh()
    let window = settingsWindow ?? SettingsWindow(model: settings)
    settingsWindow = window
    window.window.centerWhenHidden()
    host.present(window.window)
  }

  package func selectSettings(_ page: SettingsPage) { settingsWindow?.select(page) }

  private func showUntil() {
    let window = UntilWindow(now: keeper.date) { [weak self] in self?.keeper.turnOn(.until($0)) }
    untilWindow?.window.close()
    untilWindow = window
    window.window.centerWhenHidden()
    host.present(window.window)
  }

  package var look: Look {
    let isOn = keeper.state != .off && keeper.state != .low
    let left = store.current.showsCountdown ? keeper.timeLeft : nil
    return Look(face: isOn ? .awake : .asleep, title: left.map(Words.countdown) ?? "")
  }

  /// Shows the look of this moment, and again when the time that is left reads differently.
  private func show() {
    ticking?.cancel()
    lookChanged(look)
    guard store.current.showsCountdown, let left = keeper.timeLeft else { return }
    ticking = Task { [weak self] in
      try? await Task.sleep(for: .seconds(Words.nextChange(left)))
      if !Task.isCancelled { self?.show() }
    }
  }
}
