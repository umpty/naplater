import AppKit
import NaplaterCore
import NaplaterInterface
import NaplaterSystem

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
  private let clock = SystemClock()
  private let application: Application
  private var statusItem: NSStatusItem?
  private var isMenuOpen = false

  override init() {
    application = Application(
      Host(
        assertions: SystemAssertions(), clock: clock, around: SystemSurroundings(),
        programs: SystemPrograms(), hotKeys: CarbonHotKeys(), login: SystemLoginItem(),
        defaults: UserDefaults.standard, character: { KeyboardMap.current.character(for: $0) }))
    super.init()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    endOtherCopies()
    NSApp.mainMenu = WindowMenus.make()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.imagePosition = .imageLeading
    item.button?.font = .monospacedDigitSystemFont(ofSize: 0, weight: .regular)
    item.button?.target = self
    item.button?.action = #selector(pressed)
    item.button?.sendAction(on: [.leftMouseUp, .rightMouseDown])
    statusItem = item
    application.lookChanged = { [weak self] in self?.show($0) }
    application.menu.closed = { [weak self] in self?.menuClosed() }
    clock.jumped = { [weak self] in self?.application.keeper.settle() }
    application.start()
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    openMenu()
    return false
  }

  private func show(_ look: Application.Look) {
    statusItem?.button?.image = look.face.image
    statusItem?.button?.title = look.title
  }

  @objc private func pressed() {
    guard !isMenuOpen else { return }
    let event = NSApp.currentEvent
    let wantsMenu =
      event?.type == .rightMouseDown
      || event?.modifierFlags.isDisjoint(with: [.control, .option]) == false
    if wantsMenu { openMenu() } else { application.keeper.toggle() }
  }

  /// With a menu the item opens it on every click, so it only has one while it is open.
  private func openMenu() {
    isMenuOpen = true
    statusItem?.menu = application.menu.menu
    statusItem?.button?.performClick(nil)
  }

  /// AppKit is not done with the click that opened the menu. Without a menu at this moment it would count as one that
  /// switches, so the item keeps it until the next turn.
  private func menuClosed() {
    Task {
      statusItem?.menu = nil
      isMenuOpen = false
    }
  }

  /// The copy that was opened last stays, so that a new version takes over from the old one.
  private func endOtherCopies() {
    let copies = NSRunningApplication.runningApplications(
      withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
    for copy in copies where copy.processIdentifier != getpid() { copy.terminate() }
  }
}
