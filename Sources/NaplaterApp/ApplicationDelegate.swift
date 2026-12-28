import AppKit
import NaplaterCore
import NaplaterInterface
import NaplaterSystem
import OSLog

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
  private let clock = SystemClock()
  private let application: Application
  private static let endLimit = Duration.seconds(3)
  private var statusItem: NSStatusItem?
  private var hasEnded = false
  private var question: QuestionWindow?
  private var commands: ControlServer?

  override init() {
    application = Application(
      Host(
        assertions: SystemAssertions(), clock: clock, around: SystemSurroundings(),
        lidJob: SystemLidJob(
          program: Bundle.main.executableURL ?? Bundle.main.bundleURL,
          folder: ControlSocket.standard.folder, letGo: { SystemLid.letGo() }),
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
      commands = try ControlServer(.standard) { [application] in
        application.answer($0)
      } settled: {
        [application] in
        application.settled()
      }
    } catch {
      Logger().error("no commands: \(error)")
    }
    Task { await tidyUp() }
  }

  /// An image that stays mounted shows the application twice, and one that is opened from it is gone with it.
  private func tidyUp() async {
    let bundle = Bundle.main.bundleURL
    let images = await DiskImages.mounted()
    switch Installation(bundle: bundle.path(percentEncoded: false), images: images) {
    case .eject(let places): await DiskImages.eject(places)
    case .move: offerToMove(bundle)
    }
  }

  /// A question that waits in a window of its own. An alert would hold up the menu and every command.
  private func offerToMove(_ bundle: URL) {
    let window = QuestionWindow(
      "Move naplater to Applications?", yes: "Move", no: "Not Now"
    ) { [weak self] in
      Task { await self?.move(bundle) }
    }
    question = window
    window.present()
  }

  private func move(_ bundle: URL) async {
    do {
      let place = try await DiskImages.install(bundle, in: .applicationDirectory)
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.createsNewApplicationInstance = true
      // The new copy ends this one, and then ejects the image.
      try await NSWorkspace.shared.openApplication(at: place, configuration: configuration)
    } catch {
      let window = QuestionWindow("Could not move. Drag naplater to Applications", yes: "OK") {}
      question = window
      window.present()
    }
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    Task {
      await application.keeper.end()
      endNow(sender)
    }
    // The guard sees the end of this program by itself, so nobody has to wait for a launchd that is stuck.
    Task {
      try? await Task.sleep(for: Self.endLimit)
      endNow(sender)
    }
    return .terminateLater
  }

  private func endNow(_ sender: NSApplication) {
    guard !hasEnded else { return }
    hasEnded = true
    if application.keeper.heldAtEnd { SystemLid.letGo() }
    sender.reply(toApplicationShouldTerminate: true)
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
