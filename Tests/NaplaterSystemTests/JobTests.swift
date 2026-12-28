import Foundation
import NaplaterCore
import NaplaterSystem
import Testing

/// The real launchd with a program that only sleeps, under a name of its own.
@MainActor
@Suite(.serialized)
struct JobTests {
  @MainActor
  private final class Releases { var count = 0 }

  @MainActor
  private final class Bench {
    let folder = URL(filePath: "/tmp/naplater-\(UUID().uuidString.prefix(8))")
    let label = "io.github.umpty.naplater.test.\(UUID().uuidString.prefix(8))"
    let job: SystemLidJob
    let releases = Releases()
    private(set) var failures = 0

    init(program: String = "#!/bin/sh\ntrap '' USR1\nwhile :; do /bin/sleep 1; done\n") throws {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let script = folder.appending(path: "harmless")
      try program.write(to: script, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o700], ofItemAtPath: script.path(percentEncoded: false))
      job = SystemLidJob(
        program: script, folder: folder, letGo: { [releases] in releases.count += 1 }, label: label)
      job.failed = { [weak self] in self?.failures += 1 }
    }

    /// What launchd knows about the job, or nothing when it does not know it.
    func printed() throws -> String? {
      let process = Process()
      process.executableURL = URL(filePath: "/bin/launchctl")
      process.arguments = ["print", "gui/\(getuid())/\(label)"]
      let pipe = Pipe()
      process.standardOutput = pipe
      process.standardError = FileHandle.nullDevice
      try process.run()
      let output = try pipe.fileHandleForReading.readToEnd() ?? Data()
      process.waitUntilExit()
      return process.terminationStatus == 0 ? String(decoding: output, as: UTF8.self) : nil
    }

    /// The process, which stays the same as long as nobody replaces the guard.
    func process() throws -> String? {
      try printed()?.split(separator: "\n").first { $0.contains("\tpid = ") }.map(String.init)
    }

    /// A signal in the moment of its start ends it, and launchd starts it again.
    func waitForProcess() async throws {
      let start = ContinuousClock.now
      while try process() == nil {
        try #require(ContinuousClock.now - start < .seconds(60))
        try await Task.sleep(for: .milliseconds(50))
      }
    }

    func plan() throws -> LidPlan {
      try JSONDecoder().decode(
        LidPlan.self, from: Data(contentsOf: folder.appending(path: "\(label).json")))
    }

    func clean() async throws {
      job.stop()
      await job.settle()
      #expect(try printed() == nil)
      try FileManager.default.removeItem(at: folder)
    }
  }

  @Test func theLastWishWins() async throws {
    let bench = try Bench()
    _ = bench.job.start(limit: 11, deadline: nil)
    _ = bench.job.start(limit: 12, deadline: nil)
    // This one comes in the middle, while launchd is asked for the first.
    try await Task.sleep(for: .milliseconds(5))
    _ = bench.job.start(limit: 13, deadline: nil)
    await bench.job.settle()
    #expect(try bench.plan().limit == 13)
    try await bench.waitForProcess()
    #expect(bench.failures == 0)
    _ = bench.job.start(limit: 14, deadline: nil)
    bench.job.stop()
    await bench.job.settle()
    #expect(try bench.printed() == nil)
    #expect(bench.failures == 0)
    try await bench.clean()
  }

  /// A closed Mac would sleep in the moment between two guards.
  @Test func anotherPlanKeepsTheProcess() async throws {
    let bench = try Bench()
    _ = bench.job.start(limit: 10, deadline: nil)
    await bench.job.settle()
    // The script needs a moment until it hears the signal.
    try await Task.sleep(for: .milliseconds(500))
    let process = try #require(try bench.process())
    for limit in 11...15 {
      _ = bench.job.start(limit: limit, deadline: Double(limit))
      await bench.job.settle()
      #expect(try bench.plan().limit == limit)
      #expect(try bench.process() == process)
    }
    #expect(bench.failures == 0)
    try await bench.clean()
  }

  /// A copy that was killed may have left one of the same name.
  @Test func replacesAJobThatIsThere() async throws {
    let bench = try Bench()
    let before = SystemLidJob(
      program: bench.folder.appending(path: "harmless"), folder: bench.folder,
      letGo: {}, label: bench.label)
    _ = before.start(limit: 11, deadline: nil)
    await before.settle()
    before.leave()
    for limit in 12...16 {
      _ = bench.job.start(limit: limit, deadline: nil)
      await bench.job.settle()
      #expect(try bench.plan().limit == limit)
      try await bench.waitForProcess()
    }
    #expect(bench.failures == 0)
    try await bench.clean()
  }

  /// The main thread goes on while launchd is asked.
  @Test func nobodyWaitsForLaunchd() async throws {
    let bench = try Bench()
    let start = ContinuousClock.now
    for limit in 0..<50 { _ = bench.job.start(limit: limit, deadline: nil) }
    #expect(ContinuousClock.now - start < .milliseconds(100))
    try await bench.clean()
  }

  @Test func saysWhenTheGuardIsSilent() async throws {
    let bench = try Bench()
    _ = bench.job.start(limit: 11, deadline: nil)
    await bench.job.settle()
    #expect(bench.failures == 0)
    let start = ContinuousClock.now
    while bench.failures == 0, ContinuousClock.now - start < .seconds(60) {
      try await Task.sleep(for: .milliseconds(100))
    }
    #expect(bench.failures == 1)
    try await bench.clean()
  }

  /// Somebody who removes the application must not take the guard away from launchd.
  @Test func runsFromACopyOfItsOwn() async throws {
    let bench = try Bench()
    _ = bench.job.start(limit: 11, deadline: nil)
    await bench.job.settle()
    bench.job.leave()
    try await bench.waitForProcess()
    let first = try #require(try bench.process())
    try FileManager.default.removeItem(at: bench.folder.appending(path: "harmless"))
    kill(try #require(Int32(first.filter(\.isNumber))), SIGKILL)
    let start = ContinuousClock.now
    while try bench.process().map({ $0 == first }) ?? true {
      try #require(ContinuousClock.now - start < .seconds(60))
      try await Task.sleep(for: .milliseconds(50))
    }
    try await bench.clean()
  }

  @Test func makesTheCopyAgainWhenItIsNotTheSame() async throws {
    let bench = try Bench()
    let copy = bench.folder.appending(path: SystemLidJob.name)
    let path = copy.path(percentEncoded: false)
    let wanted = try Data(contentsOf: bench.folder.appending(path: "harmless"))
    // Something else in its place, the right words that others may change, and a way to another file.
    let other = bench.folder.appending(path: "other")
    try Data("#!/bin/sh\nexit 0\n".utf8).write(to: other)
    for damage in [
      { try Data("#!/bin/sh\nexit 0\n".utf8).write(to: copy) },
      {
        try wanted.write(to: copy)
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: path)
      },
      { try FileManager.default.createSymbolicLink(at: copy, withDestinationURL: other) },
    ] {
      try damage()
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o777], ofItemAtPath: bench.folder.path(percentEncoded: false))
      _ = bench.job.start(limit: 11, deadline: nil)
      await bench.job.settle()
      let attributes = try FileManager.default.attributesOfItem(atPath: path)
      #expect(attributes[.type] as? FileAttributeType == .typeRegular)
      #expect(attributes[.posixPermissions] as? Int == 0o500)
      #expect(try Data(contentsOf: copy) == wanted)
      let folder = try FileManager.default.attributesOfItem(
        atPath: bench.folder.path(percentEncoded: false))
      #expect(folder[.posixPermissions] as? Int == 0o700)
      bench.job.stop()
      await bench.job.settle()
      #expect(!FileManager.default.fileExists(atPath: path))
    }
    try await bench.clean()
  }

  /// Also when there is no guard, because one of a copy that is gone may have held the lid.
  @Test func stopAlwaysLetsGoOfTheLid() async throws {
    let bench = try Bench()
    bench.job.stop()
    await bench.job.settle()
    #expect(bench.releases.count == 1)
    _ = bench.job.start(limit: 11, deadline: nil)
    await bench.job.settle()
    #expect(bench.releases.count == 1)
    try await bench.clean()
    #expect(bench.releases.count == 2)
  }
}
