package import Foundation
package import NaplaterCore
import OSLog
import Synchronization

/// The guard as a job of launchd, which starts it again when somebody kills it. It is known to launchd only until the
/// user logs out, and never starts by itself.
///
/// launchd is asked away from the main thread, one request after the other. Waiting for it on the main thread would let
/// the run loop go on, and with it the next wish into the middle of this one.
@MainActor
package final class SystemLidJob: LidJob {
  package static let word = "lid-guard"
  private static let label = "io.github.umpty.naplater.lid"
  /// How long the guard may take until it says that it holds the lid.
  private static let patience = Duration.seconds(10)

  package var failed: () -> Void = {}
  private let launchd: Launchd
  private let application: Int32
  private let guards = ProcessWatch()
  /// What launchd should have, and nothing when that is no job. Only the last wish counts.
  private var wish: [String]?
  private var isAsked = false
  private var asking: Task<Void, Never>?
  private var waiting: Task<Void, Never>?

  /// The last three are only given by tests.
  package init(
    program: URL, folder: URL, label: String = label, environment: [String: String] = [:],
    application: Int32 = getpid()
  ) {
    self.application = application
    launchd = Launchd(
      program: program, file: folder.appending(path: "\(label).plist"), label: label,
      environment: environment)
  }

  package var hasLid: Bool { RootDomain.isLidClosed != nil }

  package func start(limit: Int, deadline: TimeInterval?) {
    ask([Self.word, "\(application)", "\(limit)", deadline.map { "\($0)" } ?? "-"])
  }

  package func stop() { ask(nil) }

  package func watch(_ process: Int32, ended: @escaping @MainActor () -> Void) {
    waiting?.cancel()
    guards.watch(process, ended: ended)
  }

  /// Returns when launchd has what was wished last.
  package func settle() async { await asking?.value }

  package func locksAtOnce() async -> Bool? {
    let program = URL(filePath: "/usr/sbin/sysadminctl")
    let answer = try? await Launchd.run(program, ["-screenLock", "status"])
    return answer.flatMap { Self.locksAtOnce($0.text) }
  }

  package nonisolated static func locksAtOnce(_ answer: String) -> Bool? {
    if answer.hasSuffix("screenLock delay is immediate") { return true }
    if answer.hasSuffix("screenLock is off") || answer.contains("screenLock delay is ") {
      return false
    }
    return nil
  }

  private func ask(_ wish: [String]?) {
    self.wish = wish
    isAsked = true
    waiting?.cancel()
    guards.watch(nil) {}
    guard asking == nil else { return }
    asking = Task {
      while isAsked {
        isAsked = false
        let wish = self.wish
        let problem = await launchd.have(wish)
        // Whatever this one became, a newer wish replaces it.
        guard !isAsked else { continue }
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
    waiting = Task {
      try? await Task.sleep(for: Self.patience)
      if !Task.isCancelled { report("the guard did not answer") }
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

  let program: URL
  let file: URL
  let label: String
  let environment: [String: String]

  private var domain: String { "gui/\(getuid())" }
  private var job: String { "\(domain)/\(label)" }

  /// Replaces what is there by a job with these words, or by nothing. Says what went wrong.
  @concurrent func have(_ words: [String]?) async -> String? {
    do {
      var answer = try await run(["bootout", job])
      guard let words else {
        try? FileManager.default.removeItem(at: file)
        return try await isKnown() ? "bootout: \(answer.text)" : nil
      }
      try write(words)
      for _ in 0..<Self.mostAttempts {
        answer = try await run(["bootstrap", domain, file.path(percentEncoded: false)])
        if answer.status == 0 { return nil }
        // Most often the one before is still there. It has other words, so it goes first.
        _ = try await run(["bootout", job])
        try await Task.sleep(for: Self.attemptInterval)
      }
      return "bootstrap: \(answer.status) \(answer.text)"
    } catch {
      return "\(error)"
    }
  }

  private func isKnown() async throws -> Bool {
    for _ in 0..<Self.mostAttempts {
      if try await run(["print", job]).status != 0 { return false }
      try await Task.sleep(for: Self.attemptInterval)
    }
    return true
  }

  private func write(_ words: [String]) throws {
    let description: [String: Any] = [
      "Label": label, "ProgramArguments": [program.path(percentEncoded: false)] + words,
      "RunAtLoad": true, "KeepAlive": ["SuccessfulExit": false], "ThrottleInterval": 1,
      "ExitTimeOut": 20, "ProcessType": "Interactive", "EnvironmentVariables": environment,
    ]
    let folder = file.deletingLastPathComponent()
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try PropertyListSerialization.data(fromPropertyList: description, format: .xml, options: 0)
      .write(to: file, options: .atomic)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o600], ofItemAtPath: file.path(percentEncoded: false))
  }

  private func run(_ arguments: [String]) async throws -> (status: Int32, text: String) {
    let (status, text) = try await Self.run(Self.program, arguments)
    return (status, text.shown)
  }

  /// Runs a program without holding up a thread. The text is what it says beside its output.
  @concurrent static func run(_ program: URL, _ arguments: [String]) async throws
    -> (status: Int32, text: String)
  {
    let process = Process()
    process.executableURL = program
    process.arguments = arguments
    let errors = Pipe()
    let text = Mutex(Data())
    process.standardOutput = FileHandle.nullDevice
    process.standardError = errors
    errors.fileHandleForReading.readabilityHandler = { handle in
      let data = handle.availableData
      if data.isEmpty { handle.readabilityHandler = nil }
      text.withLock { $0.append(data) }
    }
    let status = try await withCheckedThrowingContinuation {
      (done: CheckedContinuation<Int32, any Error>) in
      process.terminationHandler = { done.resume(returning: $0.terminationStatus) }
      do { try process.run() } catch {
        process.terminationHandler = nil
        done.resume(throwing: error)
      }
    }
    // The program can end before its last words were read here.
    for _ in 0..<mostAttempts where errors.fileHandleForReading.readabilityHandler != nil {
      try await Task.sleep(for: .milliseconds(5))
    }
    errors.fileHandleForReading.readabilityHandler = nil
    let said = String(decoding: text.withLock { $0 }, as: UTF8.self)
    return (status, said.trimmingCharacters(in: .whitespacesAndNewlines))
  }
}
