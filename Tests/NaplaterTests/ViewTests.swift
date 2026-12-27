import AppKit
import NaplaterCore
import NaplaterInterface
import Testing

/// Draws the windows without showing them. With NAPLATER_PICTURES set, they are written into that folder.
@MainActor
struct ViewTests {
  private static let looks: [(NSAppearance.Name, String)] = [(.aqua, "light"), (.darkAqua, "dark")]
  private static let turn: TimeInterval = 0.1

  @discardableResult
  private func draw(_ window: NSWindow, _ name: String, _ look: NSAppearance.Name) throws
    -> NSBitmapImageRep
  {
    window.appearance = NSAppearance(named: look)
    window.layoutIfNeeded()
    // SwiftUI follows in the next turn of the run loop.
    RunLoop.main.run(until: Date(timeIntervalSinceNow: Self.turn))
    let content = try #require(window.contentView)
    // SAFETY: AppKit keeps the frame of the window for as long as its content is in it.
    let view = unsafe content.superview ?? content
    view.displayIfNeeded()
    let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: picture)
    if let folder = ProcessInfo.processInfo.environment["NAPLATER_PICTURES"] {
      try picture.representation(using: .png, properties: [:])?.write(
        to: URL(filePath: folder).appending(path: "\(name).png"))
    }
    #expect(!window.isVisible)
    return picture
  }

  private func fill(_ stage: Stage, _ settings: SettingsModel) {
    settings.addSchedule()
    settings.update {
      $0.triggers.schedules.append(Schedule(days: [6, 7], start: 22 * 60 + 30, end: 2 * 60))
      $0.triggers.onAdapter = true
      $0.triggers.programs = [
        ProgramChoice(id: "com.apple.FinalCut", name: "Final Cut Pro"),
        ProgramChoice(
          id: "long", name: "An application with a name that does not end where it should"),
      ]
      $0.shortcut = Shortcut(
        keyCode: 45, character: "n", modifiers: [.command, .control, .option])
    }
  }

  @Test func drawsTheSettings() throws {
    let stage = Stage()
    stage.around.power = Power(isOnBattery: false, level: 100)
    var shown: [NSWindow] = []
    let application = stage.application { shown.append($0) }
    application.start()
    for isFull in [false, true] {
      if isFull {
        fill(stage, application.settings)
        stage.hotKeys.problem = .usedByApplication
        stage.hotKeys.changed()
        stage.login.refuses = true
      }
      application.menu.showSettings()
      if isFull { application.settings.setOpensAtLogin(true) }
      let window = try #require(shown.last)
      for page in SettingsPage.allCases {
        application.selectSettings(page)
        for (look, name) in Self.looks {
          let state = isFull ? "full" : "first"
          let picture = try draw(window, "settings-\(page.rawValue)-\(state)-\(name)", look)
          #expect(picture.size.width >= 480)
        }
      }
    }
    #expect(Set(shown.map(ObjectIdentifier.init)).count == 1)
  }

  @Test func drawsTheChoiceOfATime() throws {
    let stage = Stage()
    var shown: [NSWindow] = []
    let application = stage.application { shown.append($0) }
    application.menu.showUntil()
    let window = try #require(shown.last)
    for (look, name) in Self.looks { try draw(window, "until-\(name)", look) }
  }
}
