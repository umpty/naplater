import Foundation
import NaplaterCore
import NaplaterSystem
import Testing

/// The real launchd with a program that only sleeps, under a name of its own.
@MainActor
@Suite(.serialized)
struct JobTests {
  @MainActor
  private final class Bench {
    let folder = URL(filePath: "/tmp/naplater-\(UUID().uuidString.prefix(8))")
    let label = "io.github.umpty.naplater.test.\(UUID().uuidString.prefix(8))"
    let job: SystemLidJob
    private(set) var failures = 0

    init(program: String = "#!/bin/sh\nexec /bin/sleep 60\n") throws {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let script = folder.appending(path: "harmless")
      try program.write(to: script, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes(
        [.posixPermissions: 0o700], ofItemAtPath: script.path(percentEncoded: false))
      job = SystemLidJob(program: script, folder: folder, label: label)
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

    func clean() async throws {
      job.stop()
      await job.settle()
      #expect(try printed() == nil)
      try FileManager.default.removeItem(at: folder)
    }
  }

  /// The limit is the word that tells the wishes apart.
  @Test func theLastWishWins() async throws {
    let bench = try Bench()
    bench.job.start(limit: 11, deadline: nil)
    bench.job.start(limit: 12, deadline: nil)
    // This one comes in the middle, while launchd is asked for the first.
    try await Task.sleep(for: .milliseconds(5))
    bench.job.start(limit: 13, deadline: nil)
    await bench.job.settle()
    #expect(try bench.printed()?.contains("\t\t13\n") == true)
    #expect(bench.failures == 0)
    bench.job.start(limit: 14, deadline: nil)
    bench.job.stop()
    await bench.job.settle()
    #expect(try bench.printed() == nil)
    #expect(bench.failures == 0)
    try await bench.clean()
  }

  /// A copy that was killed may have left one of the same name.
  @Test func replacesAJobThatIsThere() async throws {
    let bench = try Bench()
    let before = SystemLidJob(
      program: bench.folder.appending(path: "harmless"), folder: bench.folder, label: bench.label)
    before.start(limit: 11, deadline: nil)
    await before.settle()
    for limit in 12...16 {
      bench.job.start(limit: limit, deadline: nil)
      await bench.job.settle()
      #expect(try bench.printed()?.contains("\t\t\(limit)\n") == true)
    }
    #expect(bench.failures == 0)
    try await bench.clean()
  }

  /// The main thread goes on while launchd is asked.
  @Test func nobodyWaitsForLaunchd() async throws {
    let bench = try Bench()
    let start = ContinuousClock.now
    for limit in 0..<50 { bench.job.start(limit: limit, deadline: nil) }
    #expect(ContinuousClock.now - start < .milliseconds(100))
    try await bench.clean()
  }

  @Test func saysWhenTheGuardIsSilent() async throws {
    let bench = try Bench()
    bench.job.start(limit: 11, deadline: nil)
    await bench.job.settle()
    #expect(bench.failures == 0)
    let start = ContinuousClock.now
    while bench.failures == 0, ContinuousClock.now - start < .seconds(60) {
      try await Task.sleep(for: .milliseconds(100))
    }
    #expect(bench.failures == 1)
    try await bench.clean()
  }
}
