import AppKit
import NaplaterCore
import NaplaterInterface
import NaplaterSystem

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
  private let clock = SystemClock()
  private let application: Application
  private var statusItem: NSStatusItem?

  override init() {
    application = Application(
      assertions: SystemAssertions(), clock: clock, defaults: UserDefaults.standard)
    super.init()
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    endOtherCopies()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.imagePosition = .imageLeading
    item.button?.font = .monospacedDigitSystemFont(ofSize: 0, weight: .regular)
    item.button?.target = self
    item.button?.action = #selector(pressed)
    item.button?.sendAction(on: [.leftMouseUp, .rightMouseDown])
    statusItem = item
    show(application.look)
    application.lookChanged = { [weak self] in self?.show($0) }
    application.menu.closed = { [weak self] in self?.statusItem?.menu = nil }
    clock.jumped = { [weak self] in self?.application.keeper.settle() }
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
    let event = NSApp.currentEvent
    let wantsMenu =
      event?.type == .rightMouseDown
      || event?.modifierFlags.isDisjoint(with: [.control, .option]) == false
    if wantsMenu { openMenu() } else { application.keeper.toggle() }
  }

  /// With a menu the item opens it on every click, so it only has one while it is open.
  private func openMenu() {
    statusItem?.menu = application.menu.menu
    statusItem?.button?.performClick(nil)
  }

  /// The copy that was opened last stays, so that a new version takes over from the old one.
  private func endOtherCopies() {
    let copies = NSRunningApplication.runningApplications(
      withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
    for copy in copies where copy.processIdentifier != getpid() { copy.terminate() }
  }
}
