import AppKit
import NaplaterCore
import NaplaterInterface

/// Keeps a list the way macOS does, and ends what has a limit when the time is there.
@MainActor
final class FakeAssertions: Assertions {
  var refuses: Set<Assertion.Kind> = []
  var answers = true
  /// Leaves an entry in the list although it was let go of.
  var keepsReleased = false
  /// How many calls to let go are not taken, as when macOS refuses once.
  var refusals = 0
  private(set) var least = Int.max
  /// What other programs hold.
  var others: [Assertion] = []
  private(set) var entries: [UInt32: (assertion: Assertion, limit: TimeInterval?)] = [:]
  private var last: UInt32 = 0

  func hold(_ kind: Assertion.Kind, name: String, limit: TimeInterval?) throws(AssertionRefused)
    -> UInt32
  {
    if refuses.contains(kind) { throw AssertionRefused(code: -1) }
    last += 1
    entries[last] = (Assertion(id: last, process: getpid(), type: kind.rawValue, name: name), limit)
    return last
  }

  func release(_ id: UInt32) {
    if refusals > 0 {
      refusals -= 1
    } else if !keepsReleased {
      entries[id] = nil
    }
    least = min(least, entries.count)
  }

  func list() -> [Assertion]? { answers ? entries.values.map(\.assertion) + others : nil }

  func forgetAll() { entries = [:] }
  var kinds: Set<String> { Set(entries.values.map(\.assertion.type)) }
  var limits: Set<TimeInterval?> { Set(entries.values.map(\.limit)) }
}

/// A clock that goes on when it is told to.
@MainActor
final class FakeClock: Clock {
  private(set) var now = Moment(date: Date(timeIntervalSince1970: 1_800_000_000), uptime: 1000)
  private var planned: (at: TimeInterval, action: @MainActor () -> Void)?
  var plannedIn: TimeInterval? { planned.map { $0.at - now.uptime } }

  func call(after delay: TimeInterval?, _ action: @escaping @MainActor () -> Void) {
    planned = delay.map { (now.uptime + $0, action) }
  }

  func pass(_ seconds: TimeInterval) {
    now.date += seconds
    now.uptime += seconds
    if let planned, planned.at <= now.uptime {
      self.planned = nil
      planned.action()
    }
  }

  /// Somebody sets the clock on the wall.
  func set(ahead seconds: TimeInterval) { now.date += seconds }
}

@MainActor
final class FakeStorage: PreferencesStorage {
  var values: [String: Any] = [:]
  func object(forKey key: String) -> Any? { values[key] }
  func set(_ value: Any?, forKey key: String) { values[key] = value }
}

@MainActor
final class FakeSurroundings: Surroundings {
  var changed: () -> Void = {}
  var power: Power? { didSet { changed() } }
  var running: Set<String> = [] { didSet { changed() } }
  private(set) var watched: Int32?
  private var ended: @MainActor () -> Void = {}

  func watch(_ process: Int32?, ended: @escaping @MainActor () -> Void) {
    watched = process
    self.ended = ended
  }

  func end() {
    watched = nil
    ended()
  }
}

@MainActor
final class FakeLidJob: LidJob {
  var hasLid = true
  var locks = Lid.Lock.atOnce
  var failed: () -> Void = {}
  /// Happens while the guard starts, as whatever else goes on in the application then.
  var during: () -> Void = {}
  /// The limit and the deadline of the guard that runs.
  private(set) var running: (limit: Int, deadline: TimeInterval?)?
  private(set) var starts = 0
  private var ended: @MainActor () -> Void = {}

  func start(limit: Int, deadline: TimeInterval?) -> Int {
    starts += 1
    let number = starts
    during()
    running = (limit, deadline)
    return number
  }

  /// Every guard that was ended from here.
  private(set) var stops = 0
  /// Also when none ran that is known here.
  private(set) var calls = 0

  func confirm(_ process: Int32, plan: Int, ended: @escaping @MainActor () -> Void) {
    self.ended = ended
  }

  func leave() { running = nil }

  func stop() {
    calls += 1
    if running != nil { stops += 1 }
    running = nil
  }

  func settle() async {}
  func lock() async -> Lid.Lock { locks }
  func die() { ended() }
}

/// A Mac whose lid moves when it is told to.
@MainActor
final class FakeLidMachine: LidMachine {
  var changed: () -> Void = {}
  var fellAsleep: () -> Void = {}
  var facts = LidFacts()
  var refuses = false
  /// Asks for the password as soon as the display is off.
  var locks = true
  private(set) var isHeld = false
  private(set) var done: [String] = []

  func hold(_ isOn: Bool) -> Bool {
    if refuses { return false }
    if isOn != isHeld { done.append(isOn ? "hold" : "let go") }
    isHeld = isOn
    return true
  }

  func turnDisplayOff() {
    done.append("display off")
    if locks { facts.isLocked = true }
  }
  func sleep() { done.append("sleep") }

  func change(_ change: (inout LidFacts) -> Void) {
    change(&facts)
    changed()
  }
}

@MainActor
final class FakePrograms: Programs {
  var open: [ProgramInfo] = []
  var owners: [Int32: Owner] = [:]
  var chosen: ProgramChoice?
  private(set) var shown: [String] = []

  func owner(of process: Int32) -> Owner? { owners[process] }
  func icon(at path: String) -> NSImage? { NSImage(named: NSImage.applicationIconName) }
  func icon(of identifier: String) -> NSImage? { icon(at: identifier) }
  func show(_ path: String) { shown.append(path) }
  func choose() async -> ProgramChoice? { chosen }
}

@MainActor
final class FakeHotKeys: HotKeys {
  var changed: () -> Void = {}
  var problem: ShortcutProblem?
  private(set) var actions: [Shortcut: @MainActor () -> Void] = [:]

  func register(_ shortcut: Shortcut, action: @escaping @MainActor () -> Void)
    -> Result<HotKeyRegistration, ShortcutProblem>
  {
    if let problem { return .failure(problem) }
    actions[shortcut] = action
    return .success(HotKeyRegistration { [weak self] in self?.actions[shortcut] = nil })
  }

  private(set) var listening: Shortcut.Modifiers?
  private(set) var heard: (@MainActor (UInt16, ShortcutProblem?) -> Void)?

  func listen(
    with modifiers: Shortcut.Modifiers,
    heard: @escaping @MainActor (UInt16, ShortcutProblem?) -> Void
  ) -> HotKeyRegistration {
    listening = modifiers
    self.heard = heard
    return HotKeyRegistration { [weak self] in
      self?.listening = nil
      self?.heard = nil
    }
  }
}

@MainActor
final class FakeLogin: LoginItem {
  struct Refusal: Error {}
  var isEnabled = false
  var needsApproval = false
  var refuses = false
  private(set) var openings = 0
  func openSettings() { openings += 1 }
  /// Says yes and does nothing.
  var ignores = false

  func setEnabled(_ enabled: Bool) throws {
    if refuses { throw Refusal() }
    if !ignores { isEnabled = enabled }
  }
}

/// The whole application on made surroundings.
@MainActor
struct Stage {
  let assertions = FakeAssertions()
  let clock = FakeClock()
  let around = FakeSurroundings()
  let lidJob = FakeLidJob()
  let programs = FakePrograms()
  let hotKeys = FakeHotKeys()
  let login = FakeLogin()
  let storage = FakeStorage()

  func application(present: @escaping (NSWindow) -> Void = { _ in }) -> Application {
    var host = Host(
      assertions: assertions, clock: clock, around: around, lidJob: lidJob,
      programs: programs, hotKeys: hotKeys, login: login, defaults: storage, character: { _ in "n" }
    )
    host.present = present
    return Application(host)
  }
}
