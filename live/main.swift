import AppKit
import Foundation
import IOKit.pwr_mgt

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

/// Asks macOS without starting a program, which would be most of the time that is measured.
func isListed() -> Bool {
  var answer: Unmanaged<CFDictionary>?
  guard IOPMCopyAssertionsByProcess(&answer) == kIOReturnSuccess,
    let list = answer?.takeRetainedValue() as? [NSNumber: Any], let running = running()
  else { return false }
  return list[NSNumber(value: running.processIdentifier)] != nil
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
    if type != .leftMouseUp { wait(0.05) }
  }
}

func menuItems() -> [AXUIElement] {
  guard let menu = statusItem().flatMap({ children($0).first }) else { return [] }
  return children(menu)
}

func picture(_ name: String) {
  run("/usr/sbin/screencapture", ["-x", out.appending(path: "\(name).png").path])
}

func openMenu(_ button: CGMouseButton = .right) -> Bool {
  click(button)
  return waitFor(5) { !menuItems().isEmpty } != nil
}

/// The name of a line in a menu has the words below it too, after a comma.
func isNamed(_ element: AXUIElement, _ label: String) -> Bool {
  name(element) == label || name(element).hasPrefix("\(label), ")
}

func choose(_ label: String) -> Bool {
  guard openMenu() else { return false }
  guard
    let item = menuItems().first(where: { isNamed($0, label) })
  else { return false }
  let isDone = AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
  wait(0.5)
  return isDone
}

// MARK: Disk images

func volumes() -> [String] {
  run("/bin/ls", ["/Volumes"]).split(separator: "\n").map(String.init)
    .filter { $0.lowercased().hasPrefix("naplater") }
}

func place() -> String { running()?.bundleURL?.path ?? "" }

if out.lastPathComponent == "images" {
  let image = CommandLine.arguments[2]
  let copy = FileManager.default.temporaryDirectory.appending(path: "again.dmg").path
  run("/bin/cp", [image, copy])
  run("/usr/bin/hdiutil", ["attach", "-quiet", image])
  run("/usr/bin/hdiutil", ["attach", "-quiet", copy])
  check("two images are mounted", volumes().count == 2, "\(volumes())")
  run("/usr/bin/open", ["/Applications/naplater.app"])
  wait(4)
  picture("installed")
  check(
    "the installed application ejects both", waitFor(20) { volumes().isEmpty } != nil,
    "\(volumes())")
  if let running = running() { running.terminate() }
  _ = waitFor(10) { running() == nil }

  run("/usr/bin/hdiutil", ["attach", "-quiet", image])
  run("/usr/bin/open", ["/Volumes/naplater/naplater.app"])
  wait(4)
  picture("move")
  check("it runs from the image", place().hasPrefix("/Volumes/"), place())
  func button(_ label: String) -> AXUIElement? {
    guard let running = running() else { return nil }
    var rest = children(AXUIElementCreateApplication(running.processIdentifier))
    while let element = rest.popLast() {
      let names = [kAXTitleAttribute, kAXDescriptionAttribute].map {
        attribute(element, $0) as? String
      }
      if names.contains(label) { return element }
      rest += children(element)
    }
    return nil
  }
  let move = button("Move")
  check("it offers to move", move != nil)
  let answer = run("/Volumes/naplater/naplater.app/Contents/MacOS/naplater", ["15m"])
  check("a command works meanwhile", answer.hasPrefix("Awake") && kinds() == both, answer)
  move.map { _ = AXUIElementPerformAction($0, kAXPressAction as CFString) }
  check(
    "the one in Applications runs", waitFor(30) { place().hasPrefix("/Applications/") } != nil,
    place())
  check("and the image is ejected", waitFor(30) { volumes().isEmpty } != nil, "\(volumes())")
  wait(1)
  picture("moved")
  if let running = running() { running.terminate() }
  _ = waitFor(10) { running() == nil }
  exit(failures == 0 ? 0 : 1)
}

// MARK: Lock

if out.lastPathComponent == "lock" {
  // A closed Mac locks because its display turns off, as far as it is set to ask for the password at once.
  print("     \(run("/usr/sbin/sysadminctl", ["-screenLock", "status"]))")
  run("/usr/bin/pmset", ["displaysleepnow"])
  let isLocked = waitFor(5) {
    let session = CGSessionCopyCurrentDictionary() as? [String: Any]
    return session?["CGSSessionScreenIsLocked"] as? Bool == true
  }
  let time = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenLockedTime"]
  print(
    "     the password counts from \(time ?? "-"), now it is \(Int(Date().timeIntervalSince1970))")
  print("     locked: \(isLocked.map { "\(Int($0)) ms" } ?? "no")")
  exit(0)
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
check("a click opens the menu", openMenu(.left))
let row = menuItems().first { isNamed($0, "Turn On") }
row.map { _ = AXUIElementPerformAction($0, kAXPressAction as CFString) }
let time = waitFor(5) { isListed() }
check("Turn On keeps the Mac awake", time != nil && kinds() == both, "\(Int(time ?? 0)) ms")
picture("on")
check("Turn Off is there", choose("Turn Off"))
check("it ends it", waitFor(5) { listed().isEmpty } != nil)

check("a click with the right button opens the menu", openMenu())
wait(0.5)
picture("menu-off")
let labels = menuItems().map(name)
print("     \(labels.filter { !$0.isEmpty })")
escape()

check("closing the menu does not turn it on", listed().isEmpty)

check("15 Minutes is chosen", choose("15 Minutes"))
check(
  "macOS has the limit too",
  waitFor(5) { listed().count == 2 && listed().allSatisfy { $0.contains("Timeout will fire in") } }
    != nil, "\(listed())")
check("the countdown is next to the symbol", title() == "15m", title())
check("the menu opens while awake", openMenu())
wait(0.5)
picture("menu-on")
escape()
check("closing the menu does not turn it off", kinds() == both, "\(kinds())")
check("Display is chosen", choose("Display"))
check("only the display is held", kinds() == ["PreventUserIdleDisplaySleep"], "\(kinds())")
check("Mac is chosen", choose("Mac"))
check("only the Mac is held", kinds() == ["PreventUserIdleSystemSleep"], "\(kinds())")
check("Turn Off is chosen", choose("Turn Off"))
check("nothing is held after it", waitFor(5) { listed().isEmpty } != nil, "\(listed())")
check("Mac and Display is chosen", choose("Mac and Display"))

func subitem(_ parent: String, _ label: String?) -> Bool {
  guard openMenu(),
    let item = menuItems().first(where: { name($0) == parent }),
    let menu = children(item).first,
    let choice = children(menu).first(where: { choice in label.map { isNamed(choice, $0) } ?? true }
    )
  else { return false }
  let isDone = AXUIElementPerformAction(choice, kAXPressAction as CFString) == .success
  wait(0.5)
  return isDone
}

func name(_ element: AXUIElement) -> String {
  attribute(element, kAXTitleAttribute) as? String ?? ""
}

func escape() {
  run("/usr/bin/osascript", ["-e", "tell application \"System Events\" to key code 53"])
  wait(0.5)
}

func open(_ application: String) {
  run("/usr/bin/open", ["-a", application])
  _ = waitFor(20) {
    NSWorkspace.shared.runningApplications.contains {
      $0.localizedName == application && $0.isFinishedLaunching
    }
  }
  wait(1)
}

/// Starts the application again with these preferences.
func restart(_ preferences: [String: any Encodable]) {
  if let running = running() { kill(running.processIdentifier, SIGKILL) }
  _ = waitFor { running() == nil }
  run("/usr/bin/defaults", ["delete", identifier])
  for (key, value) in preferences {
    let data = (try? JSONEncoder().encode(value)) ?? Data()
    let digits = data.map { String(format: "%02x", $0) }.joined()
    run("/usr/bin/defaults", ["write", identifier, key, "-data", digits])
  }
  run("/usr/bin/open", ["/Applications/naplater.app"])
  _ = waitFor(20) { statusItem() != nil }
  wait(1)
}

// MARK: What else keeps the Mac awake

let other = Process()
other.executableURL = URL(filePath: "/usr/bin/caffeinate")
other.arguments = ["-i", "/bin/sleep", "600"]
try other.run()
wait(1)
check("the menu opens again", openMenu())
picture("menu-others")
check("it lists what another program holds", menuItems().contains { isNamed($0, "caffeinate") })
other.terminate()
check(
  "the open menu follows the end of it",
  waitFor(10) { !menuItems().contains { isNamed($0, "caffeinate") } } != nil)
escape()

// MARK: Until something ends

check("an hour of the clock is chosen", subitem("Until", nil))
check(
  "it has a limit of at most an hour",
  listed().allSatisfy { $0.contains("Timeout will") } && !listed().isEmpty)
open("TextEdit")
check("it waits for TextEdit", subitem("Until Quit", "TextEdit"))
check("it is on", kinds() == both, "\(kinds())")
run("/usr/bin/pkill", ["-9", "-x", "TextEdit"])
check("it is off after the end of TextEdit", waitFor(5) { listed().isEmpty } != nil)

// MARK: Triggers

struct Choice: Encodable {
  let id: String
  let name: String
}

restart(["programs": [Choice(id: "com.apple.TextEdit", name: "TextEdit")]])
check("a program that does not run changes nothing", listed().isEmpty)
open("TextEdit")
check("a program that starts turns it on", waitFor(5) { kinds() == both } != nil)
check("Turn Off is chosen", choose("Turn Off"))
check("it ends it while the program runs", waitFor(5) { listed().isEmpty } != nil)
check("Turn On is chosen", choose("Turn On"))
check("it is on again", waitFor(5) { kinds() == both } != nil)
run("/usr/bin/pkill", ["-9", "-x", "TextEdit"])
wait(2)
check("the end of the program does not end what the user turned on", kinds() == both)

struct Hours: Encodable {
  let id = UUID()
  let days = Array(1...7)
  let start: Int
  let end: Int
}

let parts = Calendar.current.dateComponents([.hour, .minute], from: Date() + 60)
let start = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
restart(["schedules": [Hours(start: start, end: (start + 30) % 1440)]])
check("a schedule is off before its start", listed().isEmpty)
check("it turns on at its start", waitFor(65) { kinds() == both } != nil)
let minute = Calendar.current.component(.second, from: Date())
check("it does so on time", minute <= 2, "\(minute) s")
picture("schedule")
let format = DateFormatter()
format.dateFormat = "MMddHHmm"
run("/usr/bin/sudo", ["date", format.string(from: Date() + 3600)])
check("a clock that is set ahead ends it", waitFor(5) { listed().isEmpty } != nil)
// Not from a time server, which a worker cannot reach.
run("/usr/bin/sudo", ["date", format.string(from: Date() - 3600)])
check("the right time turns it on again", waitFor(10) { kinds() == both } != nil)

// MARK: Commands

let command = "/usr/local/bin/naplater"
run("/usr/bin/sudo", ["mkdir", "-p", "/usr/local/bin"])
run("/usr/bin/sudo", ["ln", "-sf", "/Applications/naplater.app/Contents/MacOS/naplater", command])

func ask(_ arguments: [String]) -> (status: Int32, output: String) {
  let process = Process()
  process.executableURL = URL(filePath: command)
  process.arguments = arguments
  let pipe = Pipe()
  process.standardOutput = pipe
  process.standardError = pipe
  try? process.run()
  let output = try? pipe.fileHandleForReading.readToEnd()
  process.waitUntilExit()
  return (process.terminationStatus, String(decoding: output ?? Data(), as: UTF8.self))
}

restart([:])
let length = ask(["2h"])
check("a command keeps it awake", length.status == 0 && kinds() == both, "\(length)")
let end = ask(["until", "18:00"])
check("until a time", end.status == 0 && end.output.contains("left"), "\(end)")
let waited = Process()
waited.executableURL = URL(filePath: "/bin/sleep")
waited.arguments = ["600"]
try waited.run()
let process = ask(["while", "\(waited.processIdentifier)"])
check("while a process runs", process.status == 0 && process.output.contains("sleep"), "\(process)")
waited.terminate()
check("it is off after the end of the process", waitFor(5) { listed().isEmpty } != nil)
print(ask(["status"]).output)
print(ask(["status", "--json"]).output)
let off = ask(["off"])
check("off", off.status == 0 && off.output == "Off\n" && listed().isEmpty, "\(off)")
if let running = running() { kill(running.processIdentifier, SIGKILL) }
_ = waitFor { running() == nil }
check("a killed application is off", ask(["status"]).output.hasPrefix("Off\n"))
let opened = ask(["15m"])
check("a command opens the application", opened.status == 0 && kinds() == both, "\(opened)")
let wrong = ask(["2hh"])
check("a mistake is wrong usage", wrong.status == 2)
_ = ask(["2h"])
let silent = run("/bin/sh", ["-c", "/usr/local/bin/naplater < /dev/null"])
check(
  "without a terminal it is still a command", silent.contains("left") && kinds() == both, silent)
let lid = ask(["on", "--lid"])
check("a Mac without a lid says so", lid.status == 1 && lid.output.contains("no lid"), "\(lid)")

// MARK: Shortcut and settings

struct Keys: Encodable {
  let keyCode = 45
  let character = "n"
  let modifiers = 11
}

restart(["shortcut": Keys()])
for isDown in [true, false] {
  let event = CGEvent(keyboardEventSource: nil, virtualKey: 45, keyDown: isDown)
  event?.flags = [.maskCommand, .maskControl, .maskAlternate]
  event?.post(tap: .cghidEventTap)
  wait(0.05)
}
check("the shortcut turns it on", waitFor(5) { kinds() == both } != nil)
check("the settings open", choose("Settings…"))
wait(1)
picture("settings")
func loginSwitch() -> AXUIElement? {
  guard let running = running() else { return nil }
  var rest = children(AXUIElementCreateApplication(running.processIdentifier))
  while let element = rest.popLast() {
    if attribute(element, kAXDescriptionAttribute) as? String == "Open at login"
      || name(element) == "Open at login" && !(attribute(element, kAXValueAttribute) is String)
    {
      return element
    }
    rest += children(element)
  }
  return nil
}
func opensAtLogin() -> Bool? { loginSwitch().flatMap { attribute($0, kAXValueAttribute) as? Bool } }
print("     open at login: \(opensAtLogin().map(String.init) ?? "not found")")
loginSwitch().map { _ = AXUIElementPerformAction($0, kAXPressAction as CFString) }
wait(2)
check("opening at login is on", opensAtLogin() == true)
picture("settings-login")
// The next version comes over this one, with the name in other letters.
if let running = running() { kill(running.processIdentifier, SIGKILL) }
run("/usr/bin/pkill", ["-9", "-x", "naplater"])
run("/bin/mv", ["/Applications/naplater.app", "/Applications/Naplater.app"])
let finder = run(
  "/usr/bin/osascript",
  [
    "-e", "with timeout of 60 seconds", "-e",
    "tell application \"Finder\" to duplicate (POSIX file \"\(CommandLine.arguments[1])/../new/naplater.app\" as alias) to (POSIX file \"/Applications\" as alias) with replacing",
    "-e", "end timeout",
  ])
let installed = run("/bin/ls", ["/Applications"]).split(separator: "\n").filter {
  $0.lowercased() == "naplater.app"
}
check("one application is left after an update", installed.count == 1, "\(installed) \(finder)")
run("/usr/bin/open", ["/Applications/naplater.app"])
_ = waitFor(20) { statusItem() != nil }
wait(1)
check("the settings open again", choose("Settings…"))
wait(1)
check("opening at login is still on", opensAtLogin() == true)
loginSwitch().map { _ = AXUIElementPerformAction($0, kAXPressAction as CFString) }
wait(1)
escape()

_ = choose("Turn On")
check("it is on before the end of the program", waitFor(5) { !listed().isEmpty } != nil)
if let running = running() { kill(running.processIdentifier, SIGKILL) }
check("nothing is left when the program is killed", waitFor(5) { listed().isEmpty } != nil)

print(failures == 0 ? "all right" : "\(failures) wrong")
exit(failures == 0 ? 0 : 1)
