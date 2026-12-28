package import Foundation
package import NaplaterCore
import OSLog

/// The guard as a job of launchd, which starts it again when somebody kills it. It is known to launchd only until the
/// user logs out, and never starts by itself. It runs from a copy beside its plan, so that launchd still finds it when
/// the application is gone.
///
/// launchd is asked away from the main thread, one request after the other. Waiting for it on the main thread would let
/// the run loop go on, and with it the next wish into the middle of this one.
@MainActor
package final class SystemLidJob: LidJob {
  package nonisolated static let name = "naplater-lid"
  package nonisolated static let word = "lid-guard"
  private static let label = "io.github.umpty.naplater.lid"
  /// How long the guard may take until it says that it holds the lid. After the first time it is started anew, because one
  /// that was about to end does not hear of another plan.
  private static let patience = [Duration.seconds(4), .seconds(8)]

  package var failed: () -> Void = {}
  private let launchd: Launchd
  private let application: Int32
  private let program: URL
  private let letGo: () -> Void
  private let guards = ProcessWatch()
  /// What the guard should do, and nothing when there should be none. Only the last wish counts.
  private var wish: LidPlan?
  /// Not from one, so that no plan of an application before this one has the same.
  private var lastNumber = Int.random(in: 1...1 << 40)
  private var startsAnew = false
  /// The guard can answer before launchd does.
  private var isConfirmed = false
  private var isAsked = false
  private var asking: Task<Void, Never>?
  private var waiting: Task<Void, Never>?

  /// `letGo` makes the lid count when no guard can do it. The last three are only given by tests.
  package init(
    program: URL, folder: URL, letGo: @escaping () -> Void, label: String = label,
    environment: [String: String] = [:], application: Int32 = getpid()
  ) {
    self.application = application
    self.program = program
    self.letGo = letGo
    launchd = Launchd(
      program: program, copy: folder.appending(path: Self.name),
      file: folder.appending(path: "\(label).plist"), label: label,
      environment: environment)
  }

  package var hasLid: Bool { RootDomain.isLidClosed != nil }

  package func start(limit: Int, deadline: TimeInterval?) -> Int {
    lastNumber += 1
    startsAnew = false
    isConfirmed = false
    ask(
      LidPlan(
        number: lastNumber, application: application, program: program.path(percentEncoded: false),
        limit: limit, deadline: deadline))
    return lastNumber
  }

  package func stop() {
    leave()
    ask(nil)
  }

  package func leave() {
    waiting?.cancel()
    guards.watch(nil) {}
  }

  package func confirm(_ process: Int32, plan: Int, ended: @escaping @MainActor () -> Void) {
    if plan == lastNumber {
      isConfirmed = true
      waiting?.cancel()
    }
    guards.watch(process) { [weak self] in
      // launchd starts it again. When it cannot, nobody would let go of the lid.
      self?.isConfirmed = false
      self?.waitForGuard()
      ended()
    }
  }

  /// Returns when launchd has what was wished last.
  package func settle() async { await asking?.value }

  package func lock() async -> Lid.Lock {
    switch await Self.protection() {
    case .none: return .never
    case .watch: return .watch
    case .unknown: return .unsure
    case .password: break
    }
    return await Self.setting(
      URL(filePath: "/usr/sbin/sysadminctl"), ["-screenLock", "status"], within: .seconds(4))
  }

  /// What the program says of the setting. One that does not say in time is killed, and nothing is known then.
  package nonisolated static func setting(_ program: URL, _ arguments: [String], within: Duration)
    async -> Lid.Lock
  {
    let answer = try? await Launch.run(program, arguments, within: within)
    return answer.map { lock($0.text) } ?? .unknown
  }

  @concurrent private static func protection() async -> Protection { SystemLid.protection }

  package nonisolated static func lock(_ answer: String) -> Lid.Lock {
    if answer.hasSuffix("screenLock delay is immediate") { return .atOnce }
    if answer.hasSuffix("screenLock is off") || answer.contains("screenLock delay is ") {
      return .later
    }
    return .unknown
  }

  private func ask(_ wish: LidPlan?) {
    self.wish = wish
    isAsked = true
    waiting?.cancel()
    guard asking == nil else { return }
    asking = Task {
      while isAsked {
        isAsked = false
        let wish = self.wish
        let problem = await launchd.have(wish, anew: startsAnew)
        // Whatever this one became, a newer wish replaces it.
        guard !isAsked else { continue }
        if wish == nil { letGo() }
        if let problem {
          report(problem)
        } else if wish != nil {
          waitForGuard()
        }
      }
      asking = nil
    }
  }

  private func waitForGuard() {
    waiting?.cancel()
    guard let wish, !isConfirmed else { return }
    waiting = Task {
      try? await Task.sleep(for: Self.patience[startsAnew ? 1 : 0])
      guard !Task.isCancelled else { return }
      if startsAnew { return report("the guard did not answer") }
      startsAnew = true
      ask(wish)
    }
  }

  private func report(_ problem: String) {
    Logger(subsystem: "io.github.umpty.naplater", category: "lid")
      .error("could not start: \(problem, privacy: .public)")
    failed()
  }
}

/// One job in the launchd of the user.
private struct Launchd: Sendable {
  private static let program = URL(filePath: "/bin/launchctl")
  /// launchd needs a moment to forget a job, and refuses one of the same name until then.
  private static let mostAttempts = 20
  private static let attemptInterval = Duration.milliseconds(100)
  /// Longer than a guard needs to put the Mac to sleep.
  private static let endLimit = Duration.seconds(12)

  let program: URL
  let copy: URL
  let file: URL
  let label: String
  let environment: [String: String]

  private var domain: String { "gui/\(getuid())" }
  private var job: String { "\(domain)/\(label)" }

  /// Makes the guard follow this plan, or ends it. Says what went wrong.
  @concurrent func have(_ plan: LidPlan?, anew: Bool) async -> String? {
    do {
      guard let plan else { return try await end() }
      // A guard that is done removed it, and hears of nothing any more.
      let isDone = !FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
      if anew || isDone, let problem = try await end() { return problem }
      try install()
      try write(plan)
      // A guard that runs reads the plan again and holds the lid all the while. Another one in its place would leave a
      // moment without, and a closed Mac sleeps in that moment.
      if try await run(["kill", "SIGUSR1", job]).status == 0 { return nil }
      var answer = try await run(["bootout", job])
      for _ in 0..<Self.mostAttempts {
        answer = try await run(["bootstrap", domain, file.path(percentEncoded: false)])
        if answer.status == 0 { return nil }
        // Most often the one before is still there, and does not run.
        _ = try await run(["bootout", job])
        try await Task.sleep(for: Self.attemptInterval)
      }
      return "bootstrap: \(answer.status) \(answer.text)"
    } catch {
      return "\(error)"
    }
  }

  /// One that has to put a closed Mac to sleep first gets the time for it.
  private func end() async throws -> String? {
    let answer = try await run(["bootout", job])
    defer {
      for file in [file, planFile, copy] { try? FileManager.default.removeItem(at: file) }
    }
    if try await isGone() { return nil }
    _ = try await run(["kill", "SIGKILL", job])
    _ = try await run(["bootout", job])
    return try await isGone() ? nil : "bootout: \(answer.text)"
  }

  private func isGone() async throws -> Bool {
    let limit = ContinuousClock.now + Self.endLimit
    while ContinuousClock.now < limit {
      if try await run(["print", job]).status != 0 { return true }
      try await Task.sleep(for: Self.attemptInterval)
    }
    return false
  }

  /// The copy is compared each time, and replaced when anything about it is not as it was made.
  private func install() throws {
    let folder = copy.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o700], ofItemAtPath: folder.path(percentEncoded: false))
    let wanted = try Data(contentsOf: program, options: .mappedIfSafe)
    if isOurs(copy), try Data(contentsOf: copy, options: .mappedIfSafe) == wanted { return }
    try? FileManager.default.removeItem(at: copy)
    try write(wanted, to: copy, permissions: 0o500)
  }

  private func isOurs(_ file: URL) -> Bool {
    let attributes = try? FileManager.default.attributesOfItem(
      atPath: file.path(percentEncoded: false))
    return attributes?[.type] as? FileAttributeType == .typeRegular
      && (attributes?[.ownerAccountID] as? NSNumber)?.uint32Value == getuid()
      && (attributes?[.posixPermissions] as? NSNumber)?.intValue == 0o500
  }

  private var planFile: URL { file.deletingPathExtension().appendingPathExtension("json") }

  private func write(_ plan: LidPlan) throws {
    let words = [SystemLidJob.word, planFile.path(percentEncoded: false)]
    let description: [String: Any] = [
      "Label": label, "ProgramArguments": [copy.path(percentEncoded: false)] + words,
      "RunAtLoad": true, "KeepAlive": ["SuccessfulExit": false], "ThrottleInterval": 1,
      "ExitTimeOut": 20, "ProcessType": "Interactive", "EnvironmentVariables": environment,
    ]
    try write(JSONEncoder().encode(plan), to: planFile)
    try write(
      PropertyListSerialization.data(fromPropertyList: description, format: .xml, options: 0),
      to: file)
  }

  private func write(_ data: Data, to file: URL, permissions: Int = 0o600) throws {
    try data.write(to: file, options: .atomic)
    try FileManager.default.setAttributes(
      [.posixPermissions: permissions], ofItemAtPath: file.path(percentEncoded: false))
  }

  private func run(_ arguments: [String]) async throws -> (status: Int32, text: String) {
    let (status, text) = try await Launch.run(Self.program, arguments)
    return (status, text.shown)
  }
}
