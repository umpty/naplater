import Foundation
import NaplaterCore
import NaplaterSystem
import Testing

extension RealMac {
  /// The real guard under the real launchd, which calls the real kernel. That changes how the Mac sleeps, so it only runs
  /// on a worker of GitHub or in a virtual Mac. A recorder between the guard and the kernel writes down what is sent, and
  /// gives a Mac without a lid one that files close and open.
  @MainActor
  @Suite(
    .serialized, .enabled(if: ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true"))
  struct LidJobTests {
    /// As if there were a lid, for the side of the application.
    @MainActor
    private final class Job: LidJob {
      let hasLid = true
      let job: SystemLidJob
      var failed: () -> Void {
        get { job.failed }
        set { job.failed = newValue }
      }

      init(_ job: SystemLidJob) { self.job = job }
      func start(limit: Int, deadline: TimeInterval?) -> Int {
        job.start(limit: limit, deadline: deadline)
      }
      func confirm(_ process: Int32, plan: Int, ended: @escaping @MainActor () -> Void) {
        job.confirm(process, plan: plan, ended: ended)
      }
      func leave() { job.leave() }
      func stop() { job.stop() }
      func settle() async { await job.settle() }
      func lock() async -> Lid.Lock { .atOnce }
    }

    /// The real keeper and its guard, for one program that stands in for the application, in a home of its own.
    @MainActor
    private final class Bench {
      let folder = URL(filePath: "/tmp/naplater-\(UUID().uuidString.prefix(8))")
      let label = "io.github.umpty.naplater.test.\(UUID().uuidString.prefix(8))"
      let application = Process()
      let job: Job
      let keeper: Keeper
      private(set) var news: [LidNews] = []
      private var server: ControlServer?

      var bundle: URL { folder.appending(path: "naplater.app") }
      private var stage: URL { folder.appending(path: "stage") }

      init(_ length: Length = .endless) async throws {
        let support = folder.appending(path: "Library/Application Support/Naplater")
        let programs = folder.appending(path: "naplater.app/Contents/MacOS")
        let stage = folder.appending(path: "stage")
        for folder in [programs, stage] {
          try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let program = programs.appending(path: "naplater")
        try FileManager.default.copyItem(at: SystemTests.program, to: program)
        let recorder = folder.appending(path: "recorder.dylib").path(percentEncoded: false)
        let source = URL(filePath: #filePath).deletingLastPathComponent()
          .appending(path: "../recorder/recorder.c").standardizedFileURL
        let built = try LidJobTests.run(
          "/usr/bin/xcrun",
          [
            "clang", "-dynamiclib", "-framework", "IOKit", "-framework", "CoreFoundation",
            "-framework", "CoreGraphics", "-framework", "OpenDirectory",
            source.path(percentEncoded: false), "-o", recorder,
          ])
        try #require(built.status == 0)
        application.executableURL = URL(filePath: "/bin/sleep")
        application.arguments = ["600"]
        try application.run()
        job = Job(
          SystemLidJob(
            program: program, folder: support, letGo: {}, label: label,
            environment: [
              "CFFIXED_USER_HOME": folder.path(percentEncoded: false),
              "DYLD_INSERT_LIBRARIES": recorder,
              "NAPLATER_STAGE": stage.path(percentEncoded: false),
            ],
            application: application.processIdentifier))
        let store = PreferencesStore(defaults: NoStorage())
        keeper = Keeper(
          assertions: SystemAssertions(), clock: SystemClock(), around: SystemSurroundings(),
          lidJob: job, store: store)
        let socket = ControlSocket(
          path: support.appending(path: "control").path(percentEncoded: false))
        server = try ControlServer(socket) { [weak self, keeper] request in
          if case .lidNews(let news) = request.wish {
            self?.news.append(news)
            keeper.hear(news)
          }
          return Report(keeper, scope: .mac)
        }
        keeper.turnOnWithLid(length)
        try await LidJobTests.wait("the lid is held") { keeper.lid.isHeld }
      }

      /// Every guard that said that it holds the lid.
      var holders: [Int32] {
        news.compactMap { if case .held(let process, _) = $0 { process } else { nil } }
      }

      var holder: Int32 { holders.last ?? 0 }

      var end: LidEnd? {
        news.lazy.compactMap { if case .ended(let end, _) = $0 { end } else { nil } }.first
      }

      /// What the kernel was sent, without what only repeats.
      func record() -> [String] {
        let text = try? String(contentsOf: stage.appending(path: "record"), encoding: .utf8)
        let words = (text ?? "").split(separator: "\n").map { line in
          line.split(separator: " ", maxSplits: 1).last.map(String.init) ?? ""
        }
        return words.enumerated().filter { $0.offset == 0 || words[$0.offset - 1] != $0.element }
          .map(\.element)
      }

      private var support: URL { folder.appending(path: "Library/Application Support/Naplater") }

      /// What there is for the guard.
      func files() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: support.path(percentEncoded: false))
          .filter { $0 != "control" }
      }

      func remove(_ name: String) throws {
        try FileManager.default.removeItem(at: stage.appending(path: name))
      }

      func set(_ name: String, _ text: String = "") throws {
        try Data(text.utf8).write(to: stage.appending(path: name))
      }

      /// The guard hears of the lid from macOS. Here it looks because of a signal.
      func look() { kill(holder, SIGUSR1) }

      func closeLid() async throws {
        try set("locked", "0")
        try set("closed")
        look()
        try await LidJobTests.wait("the guard sees the closed lid") { keeper.lid.isAlone }
      }

      /// What launchd says about the job, or nothing when it does not know it.
      func printed() throws -> String? {
        let answer = try LidJobTests.run("/bin/launchctl", ["print", "gui/\(getuid())/\(label)"])
        return answer.status == 0 ? answer.output : nil
      }

      func clean() async {
        job.stop()
        keeper.turnOff()
        await job.settle()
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

    private static func wait(
      _ what: Comment, _ limit: Duration = .seconds(30), _ condition: () throws -> Bool
    ) async throws {
      let start = ContinuousClock.now
      while try !condition() {
        try #require(ContinuousClock.now - start < limit, what)
        try await Task.sleep(for: .milliseconds(20))
      }
    }

    private func isGone(_ process: Int32) -> Bool { !SystemSurroundings.exists(process) }

    /// With the lid open. The guard ends, and the last thing that the kernel heard is that the lid counts.
    private func letGo(_ bench: Bench) async throws {
      try await Self.wait("the guard ends") { bench.holders.allSatisfy(isGone) }
      try await Self.wait("the lid counts again") { bench.record() == ["hold", "let go"] }
      try await cleansUp(bench)
      #expect(bench.record() == ["hold", "let go"])
    }

    /// Neither the job nor its files stay, whoever ended it.
    private func cleansUp(_ bench: Bench) async throws {
      try await Self.wait("launchd forgets the job") { try bench.printed() == nil }
      try await Self.wait("no file is left") { try bench.files().isEmpty }
    }

    /// With the lid closed. The guard asks for sleep too, after the kernel had time to do it by itself.
    private func letGoAndSleep(_ bench: Bench) async throws {
      try await Self.wait("the guard asks for sleep") {
        bench.record() == ["hold", "let go", "sleep"]
      }
      try await Self.wait("the guard ends") { bench.holders.allSatisfy(isGone) }
      try await cleansUp(bench)
      #expect(bench.record() == ["hold", "let go", "sleep"])
    }

    private func withBench(
      _ length: Length = .endless, _ test: (Bench) async throws -> Void
    ) async throws {
      let bench = try await Bench(length)
      do { try await test(bench) } catch {
        print("recorded: \(bench.record()), heard: \(bench.news)")
        await bench.clean()
        throw error
      }
      await bench.clean()
    }

    @Test func stopLetsGo() async throws {
      try await withBench { bench in
        bench.keeper.turnOff()
        try await letGo(bench)
        await bench.job.settle()
        #expect(try bench.printed() == nil)
      }
    }

    @Test func stopLetsAClosedMacSleep() async throws {
      try await withBench { bench in
        try await bench.closeLid()
        bench.keeper.turnOff()
        try await letGoAndSleep(bench)
      }
    }

    /// Another length, time, limit or trigger. In a moment without the hold a closed Mac would sleep.
    @Test func anotherEndNeverLetsGo() async throws {
      try await withBench(.seconds(7200)) { bench in
        try await bench.closeLid()
        let holder = bench.holder
        for hours in 3...8 {
          let before = bench.news.count
          bench.keeper.turnOn(.seconds(hours * 3600))
          try await Self.wait("the guard follows") { bench.news.count > before }
        }
        bench.keeper.turnOnWithLid(.until(Date() + 3600))
        await bench.job.settle()
        // Longer than the application waits for a guard before it starts another.
        try await Task.sleep(for: .seconds(6))
        #expect(bench.record() == ["hold"])
        #expect(Set(bench.holders) == [holder])
        #expect(bench.keeper.lid.isHeld)
      }
    }

    @Test func aSignalLetsGo() async throws {
      try await withBench { bench in
        kill(bench.holder, SIGTERM)
        try await letGo(bench)
      }
    }

    @Test func aSignalLetsAClosedMacSleep() async throws {
      try await withBench { bench in
        try await bench.closeLid()
        kill(bench.holder, SIGTERM)
        try await letGoAndSleep(bench)
      }
    }

    @Test func theEndOfTheApplicationLetsGo() async throws {
      try await withBench { bench in
        kill(bench.application.processIdentifier, SIGKILL)
        try await letGo(bench)
        #expect(bench.end == .gone)
      }
    }

    @Test func theEndOfTheApplicationLetsAClosedMacSleep() async throws {
      try await withBench { bench in
        try await bench.closeLid()
        kill(bench.application.processIdentifier, SIGKILL)
        try await letGoAndSleep(bench)
      }
    }

    @Test func aLowBatteryLetsAClosedMacSleep() async throws {
      try await withBench { bench in
        try await bench.closeLid()
        try bench.set("battery", "9")
        bench.look()
        try await letGoAndSleep(bench)
        #expect(bench.end == .battery)
        #expect(bench.keeper.state == .off)
      }
    }

    @Test func aMacThatDoesNotLockSleeps() async throws {
      try await withBench { bench in
        try bench.set("closed")
        bench.look()
        try await letGoAndSleep(bench)
        #expect(bench.end == .unlocked)
      }
    }

    /// The display is off and macOS says that the Mac is locked, but nobody would be asked for a password.
    @Test(arguments: ["300", "2147483647"])
    func aMacThatLocksLaterSleeps(seconds: String) async throws {
      try await withBench { bench in
        try bench.set("locked", seconds)
        try bench.set("closed")
        bench.look()
        try await letGoAndSleep(bench)
        #expect(bench.end == .unlocked)
      }
    }

    @Test func aKilledGuardComesBack() async throws {
      try await withBench { bench in
        let first = bench.holder
        kill(first, SIGKILL)
        try await Self.wait("another one holds it") { bench.holder != first }
        #expect(bench.record() == ["hold"])
      }
    }

    /// The one that comes back does not know the words that the first was started with.
    @Test func aGuardThatComesBackFollowsTheLastPlan() async throws {
      try await withBench { bench in
        let first = bench.holder
        bench.keeper.turnOn(.seconds(8))
        await bench.job.settle()
        kill(first, SIGKILL)
        try await Self.wait("another one holds it") { bench.holder != first }
        kill(bench.application.processIdentifier, SIGSTOP)
        try await letGo(bench)
        kill(bench.application.processIdentifier, SIGCONT)
      }
    }

    @Test func bothKilledAtOnceStillLetsGo() async throws {
      try await withBench { bench in
        let holder = bench.holder
        kill(bench.application.processIdentifier, SIGKILL)
        kill(holder, SIGKILL)
        try await letGo(bench)
      }
    }

    @Test func theDeadlineLetsGo() async throws {
      try await withBench(.seconds(3)) { bench in try await letGo(bench) }
    }

    @Test func movingTheApplicationToTheBinLetsGo() async throws {
      try await withBench { bench in
        try FileManager.default.moveItem(
          at: bench.bundle, to: bench.folder.appending(path: "bin.app"))
        try await letGo(bench)
      }
    }

    @Test func removingTheApplicationLetsGo() async throws {
      try await withBench { bench in
        try FileManager.default.removeItem(at: bench.bundle)
        try await letGo(bench)
      }
    }

    /// Both killed and the application removed, before launchd can start another guard.
    @Test(arguments: 1...20) func killedAndRemovedAtOnceLetsGo(attempt: Int) async throws {
      try await withBench { bench in
        let script =
          "kill -9 \(bench.application.processIdentifier) \(bench.holder); rm -rf '\(bench.bundle.path)'"
        #expect(try Self.run("/bin/sh", ["-c", script]).status == 0)
        try await letGo(bench)
      }
    }

    /// Whoever works on it goes on, and a Mac that nobody uses has to lock.
    @Test func unlockedWhileClosedItSleepsWhenItIsNotUsed() async throws {
      try await withBench { bench in
        try await bench.closeLid()
        try bench.set("unused", "5")
        // Until the guard saw that it is locked.
        try await Task.sleep(for: .seconds(6))
        try bench.remove("locked")
        try await Task.sleep(for: .seconds(15))
        #expect(bench.record() == ["hold"])
        try bench.set("unused", "121")
        try await letGoAndSleep(bench)
        #expect(bench.end == .unlocked)
      }
    }

    @Test(arguments: ["open", "unencrypted"])
    func aMacThatMayHaveNoPasswordSleeps(state: String) async throws {
      try await withBench { bench in
        try bench.set(state)
        try bench.set("locked", "0")
        try bench.set("closed")
        bench.look()
        try await letGoAndSleep(bench)
        #expect(bench.end == .unprotected)
      }
    }

    /// Ended with the lid closed, and killed before it was done.
    /// Now and then before it could say so.
    @Test(arguments: 1...10)
    func aGuardThatIsKilledAtItsEndDoesNotHoldAgain(attempt: Int) async throws {
      try await withBench { bench in
        try await bench.closeLid()
        kill(bench.holder, SIGTERM)
        try await Self.wait("it lets go") { bench.record() == ["hold", "let go"] }
        kill(bench.holder, SIGKILL)
        try await letGoAndSleep(bench)
        // Longer than the application waits for a guard before it starts another.
        try await Task.sleep(for: .seconds(5))
        #expect(Set(bench.holders).count == 1 && bench.keeper.state == .off)
        #expect(bench.record() == ["hold", "let go", "sleep"])
      }
    }

    @Test func turnedOnAgainWhileTheGuardEndsHolds() async throws {
      try await withBench { bench in
        try await bench.closeLid()
        try bench.set("battery", "9")
        bench.look()
        try await Self.wait("it lets go") { bench.end == .battery }
        try bench.set("battery", "80")
        bench.keeper.turnOnWithLid()
        try await Self.wait("it holds again") { bench.keeper.lid.isHeld }
        try await Task.sleep(for: .seconds(8))
        #expect(bench.record() == ["hold", "let go", "hold"] && bench.keeper.lid.isHeld)
      }
    }
  }
}
