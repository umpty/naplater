import AppKit
import NaplaterCore
import NaplaterInterface
import NaplaterSystem
import OSLog

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
  private let clock = SystemClock()
  private let application: Application
  private var statusItem: NSStatusItem?
  private var commands: ControlServer?

  override init() {
    application = Application(
      Host(
        assertions: SystemAssertions(), clock: clock, around: SystemSurroundings(),
        lidJob: SystemLidJob(
          program: Bundle.main.executableURL ?? Bundle.main.bundleURL,
          folder: ControlSocket.standard.folder),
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
    item.menu = application.menu.menu
    statusItem = item
    application.lookChanged = { [weak self] in self?.show($0) }
    clock.jumped = { [weak self] in self?.application.keeper.settle() }
    application.start()
    do {
      commands = try ControlServer(.standard) { [application] in application.answer($0) }
    } catch {
      Logger().error("no commands: \(error)")
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    application.keeper.letGoOfLid()
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    statusItem?.button?.performClick(nil)
    return false
  }

  private func show(_ look: Application.Look) {
    statusItem?.button?.image = look.face.image
    statusItem?.button?.title = look.title
  }

  /// The copy that was opened last stays, so that a new version takes over from the old one.
  private func endOtherCopies() {
    let copies = NSRunningApplication.runningApplications(
      withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
    for copy in copies where copy.processIdentifier != getpid() { copy.terminate() }
  }
}
