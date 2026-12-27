import Foundation
import NaplaterCore
import NaplaterSystem
import Testing

@MainActor
@Suite(.serialized)
struct SystemTests {
  /// What `pmset`, a program of its own, says about this process.
  private func pmset() throws -> String {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/pmset")
    process.arguments = ["-g", "assertions"]
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    let output = try pipe.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    return String(decoding: output, as: UTF8.self).split(separator: "\n")
      .filter { $0.contains("pid \(getpid())(") }.joined(separator: "\n")
  }

  @Test func agreesWithPmset() throws {
    let assertions = SystemAssertions()
    let keeper = Keeper(assertions: assertions, clock: SystemClock(), scope: .macAndDisplay)
    keeper.turnOn(.seconds(120))
    #expect(keeper.state != .unconfirmed)
    let mine = try #require(assertions.list()).filter { $0.process == getpid() }
    #expect(Set(mine.map(\.type)) == Set(Assertion.Kind.allCases.map(\.rawValue)))
    #expect(mine.allSatisfy { (1...120).contains($0.timeLeft ?? 0) })
    let seen = try pmset()
    #expect(seen.contains("PreventUserIdleSystemSleep named: \"Naplater\""))
    #expect(seen.contains("PreventUserIdleDisplaySleep named: \"Naplater\""))
    keeper.turnOff()
    #expect(keeper.state == .off)
    #expect(try pmset().isEmpty)
  }

  @Test func theSystemEndsItWithoutUs() async throws {
    let assertions = SystemAssertions()
    let id = try assertions.hold(.system, name: "Naplater", limit: 1)
    let isListed = { assertions.list()?.contains { $0.id == id } }
    #expect(isListed() == true)
    let start = ContinuousClock.now
    while isListed() != false, ContinuousClock.now - start < .seconds(60) {
      try await Task.sleep(for: .milliseconds(100))
    }
    #expect(isListed() == false)
  }

  @Test func readsOnlyWhatItUnderstands() {
    #expect(Assertion(process: 1, entry: [:]) == nil)
    #expect(Assertion(process: 1, entry: ["AssertionId": "7", "AssertType": 3]) == nil)
    #expect(
      Assertion(process: 1, entry: ["AssertionId": 7, "AssertType": "X", "AssertLevel": 0]) == nil)
    let entry: [String: Any] = ["AssertionId": 7, "AssertType": "X", "AssertLevel": 255]
    #expect(
      Assertion(process: 1, entry: entry) == Assertion(id: 7, process: 1, type: "X", name: ""))
  }

  @Test func theClockCallsOnce() async {
    let clock = SystemClock()
    let before = clock.now
    clock.call(after: 60) { Issue.record("was replaced") }
    await withCheckedContinuation { done in
      clock.call(after: 0.05) { done.resume() }
    }
    #expect(clock.now.uptime - before.uptime >= 0.05)
    #expect(clock.now.date > before.date)
  }

  private func run(_ arguments: [String]) throws -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = Bundle(for: Marker.self).bundleURL.deletingLastPathComponent()
      .appending(path: "naplater")
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let output = try pipe.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: output, as: UTF8.self))
  }

  @Test func answersFromTheTerminal() throws {
    #expect(try run(["--version"]).output == "0.1.0\n")
    #expect(try run(["--help"]).output.hasPrefix("USAGE"))
    #expect(try run(["-h"]).status == 0)
    let wrong = try run(["nonsense"])
    #expect(wrong.status == 2)
    #expect(wrong.output.contains("USAGE"))
  }
}

private final class Marker {}
