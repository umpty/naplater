import AppKit
import Foundation

// Uses the installed application the way a person does, and asks pmset what became of it.
guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" else {
  print("live tests take over the screen and the mouse, so they only run on a worker of GitHub")
  exit(2)
}

let identifier = "io.github.umpty.naplater"
let out = URL(filePath: CommandLine.arguments[1])
var failures = 0

func check(_ name: String, _ isRight: Bool, _ detail: @autoclosure () -> String = "") {
  print("\(isRight ? "ok  " : "FAIL") \(name) \(detail())")
  if !isRight { failures += 1 }
}

func wait(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

func waitFor(_ limit: Double = 10, _ condition: () -> Bool) -> Double? {
  let start = ContinuousClock.now
  while !condition() {
    if ContinuousClock.now - start > .seconds(limit) { return nil }
    usleep(2000)
  }
  return (ContinuousClock.now - start) / .milliseconds(1)
}

@discardableResult
func run(_ program: String, _ arguments: [String]) -> String {
  let process = Process()
  process.executableURL = URL(filePath: program)
  process.arguments = arguments
  let pipe = Pipe()
  process.standardOutput = pipe
  try? process.run()
  let output = try? pipe.fileHandleForReading.readToEnd()
  process.waitUntilExit()
  return String(decoding: output ?? Data(), as: UTF8.self)
}

func running() -> NSRunningApplication? {
  NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first
}

/// The lines of pmset about the application, with the line below each that has its time limit.
func listed() -> [String] {
  let lines = run("/usr/bin/pmset", ["-g", "assertions"]).split(separator: "\n").map(String.init)
  return lines.indices.filter { lines[$0].contains("(naplater):") }.map {
    lines[$0] + ($0 + 1 < lines.count && lines[$0 + 1].contains("Timeout") ? lines[$0 + 1] : "")
  }
}

func kinds() -> Set<String> {
  Set(
    ["PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep"].filter { kind in
      listed().contains { $0.contains(kind) }
    })
}

let both: Set = ["PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep"]

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
  var value: AnyObject?
  AXUIElementCopyAttributeValue(element, name as CFString, &value)
  return value
}

func children(_ element: AXUIElement) -> [AXUIElement] {
  attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
}

func statusItem() -> AXUIElement? {
  guard let running = running(),
    let bar = attribute(
      AXUIElementCreateApplication(running.processIdentifier), "AXExtrasMenuBar")
  else { return nil }
  return children(unsafeDowncast(bar, to: AXUIElement.self)).first
}

func title() -> String {
  statusItem().flatMap { attribute($0, kAXTitleAttribute) as? String } ?? ""
}

func frame(_ element: AXUIElement) -> CGRect? {
  guard let value = attribute(element, "AXFrame") else { return nil }
  var area = CGRect.zero
  return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgRect, &area) ? area : nil
}

func click(_ button: CGMouseButton) {
  guard let area = statusItem().flatMap(frame) else { return }
  let point = CGPoint(x: area.midX, y: area.midY)
  let types: [CGEventType] =
    button == .left ? [.leftMouseDown, .leftMouseUp] : [.rightMouseDown, .rightMouseUp]
  for type in [.mouseMoved] + types {
    CGEvent(
      mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button)?
      .post(tap: .cghidEventTap)
    wait(0.05)
  }
}

func menuItems() -> [AXUIElement] {
  guard let menu = statusItem().flatMap({ children($0).first }) else { return [] }
  return children(menu)
}

func picture(_ name: String) {
  run("/usr/sbin/screencapture", ["-x", out.appending(path: "\(name).png").path])
}

func openMenu() -> Bool {
  click(.right)
  return waitFor(5) { !menuItems().isEmpty } != nil
}

func choose(_ label: String) -> Bool {
  guard openMenu() else { return false }
  guard
    let item = menuItems().first(where: { attribute($0, kAXTitleAttribute) as? String == label })
  else { return false }
  let isDone = AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
  wait(0.5)
  return isDone
}

guard waitFor(20, { statusItem() != nil }) != nil else {
  print("FAIL there is no symbol in the menu bar")
  exit(1)
}
check("nothing is kept awake at the start", listed().isEmpty)
// The first made click on the menu bar is lost, also on the symbols of the system.
click(.right)
wait(1)
if !menuItems().isEmpty {
  run("/usr/bin/osascript", ["-e", "tell application \"System Events\" to key code 53"])
}
wait(1)

picture("off")
click(.left)
let time = waitFor(5) { kinds() == both }
check("a click keeps the Mac awake", time != nil, "\(Int(time ?? 0)) ms")
picture("on")
click(.left)
check("a second click ends it", waitFor(5) { listed().isEmpty } != nil)

check("a click with the right button opens the menu", openMenu())
wait(0.5)
picture("menu-off")
let labels = menuItems().compactMap { attribute($0, kAXTitleAttribute) as? String }
print("     \(labels.filter { !$0.isEmpty })")
run("/usr/bin/osascript", ["-e", "tell application \"System Events\" to key code 53"])
wait(0.5)

check("15 Minutes is chosen", choose("15 Minutes"))
check(
  "macOS has the limit too",
  waitFor(5) { listed().count == 2 && listed().allSatisfy { $0.contains("Timeout will fire in") } }
    != nil, "\(listed())")
check("the countdown is next to the symbol", title() == "15m", title())
check("the menu opens while awake", openMenu())
wait(0.5)
picture("menu-on")
run("/usr/bin/osascript", ["-e", "tell application \"System Events\" to key code 53"])
wait(0.5)
check("Display is chosen", choose("Display"))
check("only the display is held", kinds() == ["PreventUserIdleDisplaySleep"], "\(kinds())")
check("Mac is chosen", choose("Mac"))
check("only the Mac is held", kinds() == ["PreventUserIdleSystemSleep"], "\(kinds())")
check("Turn Off is chosen", choose("Turn Off"))
check("nothing is held after it", listed().isEmpty)

click(.left)
check("it is on before the end of the program", waitFor(5) { !listed().isEmpty } != nil)
if let running = running() { kill(running.processIdentifier, SIGKILL) }
check("nothing is left when the program is killed", waitFor(5) { listed().isEmpty } != nil)

print(failures == 0 ? "all right" : "\(failures) wrong")
exit(failures == 0 ? 0 : 1)
