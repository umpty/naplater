import AppKit
import NaplaterCore
import NaplaterInterface
import Testing

@MainActor
struct InterfaceTests {
  let stage = Stage()
  let application: Application
  private var assertions: FakeAssertions { stage.assertions }
  private var clock: FakeClock { stage.clock }

  init() { application = stage.application() }

  private var menu: NSMenu { application.menu.menu }

  private func open() { application.menu.menuNeedsUpdate(menu) }

  private func click(_ title: String) throws {
    open()
    let item = try #require(menu.items.first { $0.title == title })
    let action = try #require(item.action)
    #expect(item.isEnabled)
    #expect(NSApplication.shared.sendAction(action, to: item.target, from: item))
  }

  @Test func switchesFromTheMenu() throws {
    try click("Turn On")
    #expect(application.look == .init(face: .awake, title: ""))
    open()
    #expect(menu.items[0].title == "Turn Off")
    #expect(menu.items[0].subtitle == "Awake")
    try click("Turn Off")
    #expect(application.look == .init(face: .asleep, title: ""))
    #expect(assertions.entries.isEmpty)
  }

  /// The time ended while the menu was open, and the line still says Turn Off.
  @Test func aClickDoesWhatTheLineSaid() throws {
    try click("15 Minutes")
    open()
    let item = menu.items[0]
    #expect(item.title == "Turn Off")
    clock.pass(16 * 60)
    #expect(application.look.face == .asleep)
    let action = try #require(item.action)
    #expect(NSApplication.shared.sendAction(action, to: item.target, from: item))
    #expect(application.look.face == .asleep && assertions.entries.isEmpty)
  }

  @Test func openingAndClosingTheMenuChangesNothing() throws {
    for isOn in [false, true] {
      if isOn { try click("Turn On") }
      let before = application.look
      open()
      application.menu.menuWillOpen(menu)
      application.menu.menuDidClose(menu)
      #expect(application.look == before)
    }
  }

  @Test func countsDownNextToTheIcon() throws {
    try click("2 Hours")
    #expect(application.look.title == "2h")
    clock.pass(18 * 60)
    #expect(application.look.title == "1h 42m")
    open()
    #expect(menu.items[0].subtitle?.hasSuffix("1h 42m left") == true)
  }

  @Test func showsTheEnd() throws {
    var looks: [Application.Look] = []
    application.lookChanged = { looks.append($0) }
    try click("15 Minutes")
    clock.pass(900)
    #expect(looks == [.init(face: .awake, title: "15m"), .init(face: .asleep, title: "")])
  }

  @Test func changesTheScopeWhileAwake() throws {
    try click("1 Hour")
    try click("Display")
    #expect(assertions.kinds == [Assertion.Kind.display.rawValue])
    #expect(application.keeper.timeLeft == 3600)
    open()
    #expect(menu.items.filter { $0.state == .on }.map(\.title) == ["Display"])
    #expect(stage.storage.values["scope"] as? String == "display")
  }

  @Test func saysWhenTheSystemRefuses() throws {
    assertions.refuses = [.display]
    try click("Turn On")
    open()
    #expect(menu.items[0].subtitle == "Not confirmed by macOS")
  }

  @Test func drawsBothFaces() throws {
    let pictures = try Face.allCases.map { face in
      try #require(face.image.tiffRepresentation)
    }
    #expect(pictures[0] != pictures[1])
    #expect(Face.allCases.allSatisfy { $0.image.isTemplate })
  }

  @Test func offersTheNextHours() throws {
    open()
    let until = try #require(menu.items.first { $0.title == "Until" }?.submenu)
    #expect(until.items.count == 14)
    let first = try #require(until.items.first)
    let action = try #require(first.action)
    #expect(NSApplication.shared.sendAction(action, to: first.target, from: first))
    let left = try #require(application.keeper.timeLeft)
    #expect((1...3600).contains(left))
  }

  @Test func staysUntilAnApplicationQuits() throws {
    stage.programs.open = [
      ProgramInfo(process: 9, choice: ProgramChoice(id: "x.y", name: "Xcode"), icon: nil)
    ]
    open()
    let item = try #require(
      menu.items.first { $0.title == "Until Quit" }?.submenu?.items.first)
    let action = try #require(item.action)
    #expect(item.title == "Xcode")
    #expect(NSApplication.shared.sendAction(action, to: item.target, from: item))
    #expect(stage.around.watched == 9)
  }

  @Test func listsWhatElseHolds() throws {
    open()
    #expect(menu.items.contains { $0.title == "Nothing" && !$0.isEnabled })
    stage.programs.owners[5] = Owner(name: "Music", bundle: "/Applications/Music.app")
    var music = Assertion(
      id: 900, process: 4, type: Assertion.Kind.system.rawValue, name: "context",
      started: clock.now.date)
    music.client = 5
    music.resources = ["audio-out", "speaker"]
    stage.assertions.others = [music]
    application.menu.follow()
    let item = try #require(menu.items.first { $0.title == "Music" })
    #expect(item.subtitle == "Sound, since \(Words.time(clock.now.date))")
    #expect(item.image != nil)
    try click("Music")
    #expect(stage.programs.shown == ["/Applications/Music.app"])
    stage.assertions.others = []
    application.menu.follow()
    #expect(!menu.items.contains { $0.title == "Music" })
    stage.assertions.answers = false
    application.menu.follow()
    #expect(menu.items.contains { $0.title == "No answer from macOS" })
  }

  @Test func neverListsItself() throws {
    try click("Turn On")
    open()
    #expect(menu.items.contains { $0.title == "Nothing" })
  }

  @Test func saysThatTheBatteryIsLow() throws {
    stage.around.power = Power(isOnBattery: true, level: 50)
    try click("Turn On")
    stage.around.power?.level = 5
    #expect(application.look == .init(face: .asleep, title: ""))
    open()
    #expect(menu.items[0].title == "Turn On")
    #expect(menu.items[0].subtitle == "Battery is low")
  }

  @Test func hidesTheCountdown() throws {
    application.settings.update { $0.showsCountdown = false }
    try click("1 Hour")
    #expect(application.look == .init(face: .awake, title: ""))
  }

  @Test func turnOnLastsAsLongAsChosen() throws {
    application.settings.update { $0.onMinutes = 30 }
    try click("Turn On")
    #expect(application.keeper.timeLeft == 1800)
  }

  @Test func theShortcutSwitches() throws {
    let shortcut = Shortcut(keyCode: 45, character: "n", modifiers: [.command, .control])
    application.start()
    application.settings.setShortcut(shortcut)
    #expect(application.settings.shortcutProblem == nil)
    let press = try #require(stage.hotKeys.actions[shortcut])
    press()
    #expect(application.look.face == .awake)
    open()
    #expect(menu.items[0].keyEquivalent == "n")
    application.settings.setShortcut(nil)
    #expect(stage.hotKeys.actions.isEmpty)
  }

  @Test func keepsTheShortcutWhenTheNewOneIsTaken() {
    let first = Shortcut(keyCode: 45, character: "n", modifiers: [.command, .control])
    let second = Shortcut(keyCode: 46, character: "m", modifiers: [.command])
    application.settings.setShortcut(first)
    stage.hotKeys.problem = .usedByApplication
    application.settings.setShortcut(second)
    #expect(application.settings.preferences.shortcut == first)
    #expect(application.settings.shortcutProblem == "⌘M used by another application")
  }

  @Test func saysWhenLoginIsRefused() {
    let settings = application.settings
    settings.setOpensAtLogin(true)
    #expect(settings.opensAtLogin && settings.loginProblem == nil)
    stage.login.ignores = true
    settings.setOpensAtLogin(false)
    #expect(settings.opensAtLogin && settings.loginProblem != nil)
    stage.login.refuses = true
    settings.setOpensAtLogin(false)
    #expect(settings.opensAtLogin && settings.loginProblem == "Refused by macOS")
    stage.login.refuses = false
    stage.login.isEnabled = false
    stage.login.needsApproval = true
    settings.setOpensAtLogin(true)
    #expect(!settings.opensAtLogin)
    #expect(settings.loginProblem == "Switched off in Login Items")
    settings.openLoginItems()
    #expect(stage.login.openings == 1)
  }

  @Test func changesSchedulesAndPrograms() async {
    let settings = application.settings
    settings.addSchedule()
    let schedule = settings.preferences.triggers.schedules[0]
    settings.change(schedule) { $0.days = [1] }
    #expect(settings.preferences.triggers.schedules[0].days == [1])
    settings.remove(schedule)
    #expect(settings.preferences.triggers.schedules.isEmpty)
    let program = ProgramChoice(id: "x.y", name: "X")
    stage.programs.chosen = program
    await settings.addOther()
    await settings.addOther()
    #expect(settings.preferences.triggers.programs == [program])
    settings.remove(program)
    #expect(settings.preferences.triggers.programs.isEmpty)
  }

  @Test func theNextTimeIsTodayOrTomorrow() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Amsterdam"))
    let now = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 18, minute: 30)))
    let later = UntilView.next(now + 60, after: now, calendar)
    #expect(later.timeIntervalSince(now) == 60)
    let earlier = UntilView.next(now - 60, after: now, calendar)
    #expect(earlier.timeIntervalSince(now) == 86_340)
  }

  @Test func opensItsWindowsFromTheMenu() throws {
    var shown: [NSWindow] = []
    let application = stage.application { shown.append($0) }
    let menu = application.menu.menu
    application.menu.menuNeedsUpdate(menu)
    let until = try #require(menu.items.first { $0.title == "Until" }?.submenu)
    for item in [menu.items.first { $0.title == "Settings…" }, until.items.last] {
      let item = try #require(item)
      let action = try #require(item.action)
      #expect(NSApplication.shared.sendAction(action, to: item.target, from: item))
    }
    #expect(shown.map(\.title) == ["General", "Keep Awake Until"])
    let keys = WindowMenus.make().items.compactMap(\.submenu).flatMap(\.items).map(\.keyEquivalent)
    #expect(keys == ["q", "w"])
  }

  @Test func asksAQuestionWithoutHoldingAnythingUp() {
    var isAgreed = false
    let question = QuestionWindow("Move?", yes: "Move", no: "Not Now") { isAgreed = true }
    #expect(question.window.title == "naplater" && !question.window.isVisible)
    #expect(NSApplication.shared.modalWindow == nil && !isAgreed)
  }

  @Test func offersTheLidOnlyWhereThereIsOne() throws {
    open()
    let item = try #require(menu.items.first { $0.title == "With Lid Closed" })
    #expect(item.state == .off)
    try click("With Lid Closed")
    open()
    #expect(item.state == .on && item.subtitle == "Starting")
    application.keeper.hear(.held(5, plan: 1))
    application.menu.follow()
    #expect(item.state == .on && item.subtitle == nil)
    try click("Turn Off")
    open()
    #expect(item.state == .off && stage.lidJob.running == nil)
    stage.lidJob.hasLid = false
    open()
    #expect(!menu.items.contains { $0.title == "With Lid Closed" })
  }
}
