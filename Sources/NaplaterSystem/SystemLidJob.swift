package import Foundation
package import NaplaterCore

/// The guard as a job of launchd, which starts it again when somebody kills it. It is known to launchd only until the
/// user logs out, and never starts by itself.
@MainActor
package final class SystemLidJob: LidJob {
  package struct Failure: Error {
    package let text: String
  }

  package static let word = "lid-guard"
  private static let label = "io.github.umpty.naplater.lid"
  private static let launchctl = URL(filePath: "/bin/launchctl")
  private let program: URL
  private let label: String
  private let file: URL
  private let environment: [String: String]
  private let application: Int32
  private let around = ProcessWatch()

  /// The last three are only given by tests.
  package init(
    program: URL, folder: URL, label: String = label, environment: [String: String] = [:],
    application: Int32 = getpid()
  ) {
    self.application = application
    self.program = program
    self.label = label
    self.environment = environment
    file = folder.appending(path: "\(label).plist")
  }

  package var hasLid: Bool { RootDomain.isLidClosed != nil }

  private var domain: String { "gui/\(getuid())" }

  package func start(limit: Int, deadline: TimeInterval?) throws {
    stop()
    let arguments = [
      program.path(percentEncoded: false), Self.word, "\(application)", "\(limit)",
      deadline.map { "\($0)" } ?? "-",
    ]
    let job: [String: Any] = [
      "Label": label, "ProgramArguments": arguments, "RunAtLoad": true,
      "KeepAlive": ["SuccessfulExit": false], "ThrottleInterval": 1, "ExitTimeOut": 20,
      "ProcessType": "Interactive", "EnvironmentVariables": environment,
    ]
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
      .write(to: file, options: .atomic)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o600], ofItemAtPath: file.path(percentEncoded: false))
    let status = try run(["bootstrap", domain, file.path(percentEncoded: false)])
    guard status == 0 else { throw Failure(text: "launchctl ended with \(status)") }
  }

  package func watch(_ process: Int32, ended: @escaping @MainActor () -> Void) {
    around.watch(process, ended: ended)
  }

  package func stop() {
    around.watch(nil) {}
    _ = try? run(["bootout", "\(domain)/\(label)"])
    try? FileManager.default.removeItem(at: file)
  }

  private func run(_ arguments: [String]) throws -> Int32 {
    let process = Process()
    process.executableURL = Self.launchctl
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus
  }
}
