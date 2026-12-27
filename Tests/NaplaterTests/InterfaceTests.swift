import AppKit
import NaplaterCore
import NaplaterInterface
import Testing

@MainActor
struct InterfaceTests {
  let assertions = FakeAssertions()
  let clock = FakeClock()
  let storage = FakeStorage()
  let application: Application

  init() {
    application = Application(assertions: assertions, clock: clock, defaults: storage)
  }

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
    #expect(storage.values["scope"] as? String == "display")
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
}
