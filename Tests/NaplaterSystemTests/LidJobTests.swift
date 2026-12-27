import Foundation
import NaplaterCore
import NaplaterSystem
import Testing

/// The real guard under the real launchd, which calls the real kernel. That changes how the Mac sleeps, so it only runs
/// on a worker of GitHub.
@MainActor
@Suite(
  .serialized, .enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"))
struct LidJobTests {
  /// One guard for one program that stands in for the application, in a home of its own.
  @MainActor
  private final class Bench {
    let folder = URL(filePath: "/tmp/naplater-\(UUID().uuidString.prefix(8))")
    let label = "io.github.umpty.naplater.test.\(UUID().uuidString.prefix(8))"
    let application = Process()
    let program: URL
    private(set) var news: [LidNews] = []
    private(set) var job: SystemLidJob?
    private var server: ControlServer?
    private let start = Date()

    var bundle: URL { folder.appending(path: "naplater.app") }

    init(deadline: TimeInterval? = nil) throws {
      let programs = folder.appending(path: "naplater.app/Contents/MacOS")
      try FileManager.default.createDirectory(at: programs, withIntermediateDirectories: true)
      program = programs.appending(path: "naplater")
      try FileManager.default.copyItem(at: SystemTests.program, to: program)
      application.executableURL = URL(filePath: "/bin/sleep")
      application.arguments = ["600"]
      try application.run()
      let support = folder.appending(path: "Library/Application Support/Naplater")
      let socket = ControlSocket(
        path: support.appending(path: "control").path(percentEncoded: false))
      let report = try JSONDecoder().decode(
        Report.self,
        from: Data(#"{"process":1,"scope":"mac","withLid":true,"state":"awake"}"#.utf8))
      server = try ControlServer(socket) { [weak self] request in
        if case .lidNews(let news) = request.wish { self?.news.append(news) }
        return report
      }
      let job = SystemLidJob(
        program: program, folder: support, label: label,
        environment: ["CFFIXED_USER_HOME": folder.path(percentEncoded: false)],
        application: application.processIdentifier)
      self.job = job
      try job.start(limit: 10, deadline: deadline)
    }

    /// Processes of the guard that said that they hold the lid.
    var holders: [Int32] {
      news.compactMap { if case .held(let process) = $0 { process } else { nil } }
    }

    /// Lines such as `hold: 0`, which has the answer of the kernel.
    func log(_ process: Int32? = nil) throws -> [String] {
      let output = try LidJobTests.run(
        "/usr/bin/log",
        [
          "show", "--start",
          start.formatted(
            .verbatim(
              "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
              timeZone: .current, calendar: .current)), "--style", "ndjson", "--predicate",
          "subsystem == 'io.github.umpty.naplater' AND category == 'lid'",
        ]
      ).output
      return output.split(separator: "\n").compactMap { line in
        guard
          let entry = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
          (entry["processImagePath"] as? String)?.contains(folder.lastPathComponent) == true
        else { return nil }
        return entry["eventMessage"] as? String
      }
    }

    var isLoaded: Bool {
      (try? LidJobTests.run("/bin/launchctl", ["print", "gui/\(getuid())/\(label)"]).status) == 0
    }

    func clean() {
      job?.stop()
      if application.isRunning { application.terminate() }
      try? FileManager.default.removeItem(at: folder)
    }
  }

  private nonisolated static func run(_ program: String, _ arguments: [String]) throws
    -> (status: Int32, output: String)
  {
    let process = Process()
    process.executableURL = URL(filePath: program)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    try process.run()
    let output = try pipe.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: output, as: UTF8.self))
  }

  private func wait(
    _ what: Comment, _ limit: Duration = .seconds(30), _ condition: () throws -> Bool
  ) async throws {
    let start = ContinuousClock.now
    while try !condition() {
      try #require(ContinuousClock.now - start < limit, what)
      try await Task.sleep(for: .milliseconds(100))
    }
  }

  private func isGone(_ process: Int32) -> Bool { !SystemSurroundings.exists(process) }

  private func letGo(_ bench: Bench) async throws {
    try await wait("the guard ends") { bench.holders.allSatisfy(isGone) }
    try await wait("the lid is let go of") { try bench.log().last == "let go: 0" }
  }

  @Test func stopLetsGo() async throws {
    let bench = try Bench()
    defer { bench.clean() }
    try await wait("the lid is held") { bench.holders.count == 1 }
    try await wait("the kernel took it") { try bench.log() == ["hold: 0"] }
    bench.job?.stop()
    try await letGo(bench)
    #expect(!bench.isLoaded)
  }

  @Test func theEndOfTheApplicationLetsGo() async throws {
    let bench = try Bench()
    defer { bench.clean() }
    try await wait("the lid is held") { bench.holders.count == 1 }
    kill(bench.application.processIdentifier, SIGKILL)
    try await letGo(bench)
    #expect(bench.news.last == .ended(.gone))
  }

  @Test func aKilledGuardComesBack() async throws {
    let bench = try Bench()
    defer { bench.clean() }
    try await wait("the lid is held") { bench.holders.count == 1 }
    kill(bench.holders[0], SIGKILL)
    try await wait("another one holds it") { bench.holders.count == 2 }
    #expect(bench.holders[0] != bench.holders[1])
  }

  @Test func bothKilledAtOnceStillLetsGo() async throws {
    let bench = try Bench()
    defer { bench.clean() }
    try await wait("the lid is held") { bench.holders.count == 1 }
    let holder = bench.holders[0]
    kill(bench.application.processIdentifier, SIGKILL)
    kill(holder, SIGKILL)
    try await wait("launchd starts another one, which lets go") {
      try bench.log().last == "let go: 0"
    }
    try await letGo(bench)
  }

  @Test func theDeadlineCountsWithoutTheApplication() async throws {
    let bench = try Bench(deadline: SystemClock().now.uptime + 5)
    defer { bench.clean() }
    kill(bench.application.processIdentifier, SIGSTOP)
    try await letGo(bench)
    kill(bench.application.processIdentifier, SIGCONT)
    #expect(bench.news.last == .ended(.time))
  }

  @Test func movingTheApplicationToTheBinLetsGo() async throws {
    let bench = try Bench()
    defer { bench.clean() }
    try await wait("the lid is held") { bench.holders.count == 1 }
    try FileManager.default.moveItem(
      at: bench.bundle, to: bench.folder.appending(path: "bin.app"))
    try await letGo(bench)
  }

  @Test func removingTheApplicationLetsGo() async throws {
    let bench = try Bench()
    defer { bench.clean() }
    try await wait("the lid is held") { bench.holders.count == 1 }
    try FileManager.default.removeItem(at: bench.bundle)
    try await letGo(bench)
  }
}
