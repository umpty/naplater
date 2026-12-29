import Foundation
import NaplaterCore
import NaplaterInterface
import NaplaterSystem
import Testing

/// Keeps nothing, so that no test meets the preferences of the user.
@MainActor
final class NoStorage: PreferencesStorage {
  func object(forKey key: String) -> Any? { nil }
  func set(_ value: Any?, forKey key: String) {}
}

@MainActor
final class NoLid: LidJob {
  let hasLid = false
  var failed: () -> Void = {}
  func start(limit: Int, deadline: TimeInterval?) -> Int { 0 }
  func confirm(_ process: Int32, plan: Int, ended: @escaping @MainActor () -> Void) {}
  func leave() {}
  func stop() {}
  func settle() async {}
  func lock() async -> Lid.Lock { .unknown }
}

extension RealMac {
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
      let keeper = Keeper(
        assertions: assertions, clock: SystemClock(), around: SystemSurroundings(), lidJob: NoLid(),
        store: PreferencesStore(defaults: NoStorage()))
      keeper.turnOn(.seconds(120))
      #expect(keeper.state != .unconfirmed)
      let mine = try #require(assertions.list()).filter { $0.process == getpid() }
      #expect(Set(mine.map(\.type)) == Set(Assertion.Kind.allCases.map(\.rawValue)))
      #expect(mine.allSatisfy { (1...125).contains($0.timeLeft ?? 0) })
      let seen = try pmset()
      #expect(seen.contains("PreventUserIdleSystemSleep named: \"naplater\""))
      #expect(seen.contains("PreventUserIdleDisplaySleep named: \"naplater\""))
      keeper.turnOff()
      #expect(keeper.state == .off)
      #expect(try pmset().isEmpty)
    }

    @Test func theSystemEndsItWithoutUs() async throws {
      let assertions = SystemAssertions()
      let id = try assertions.hold(.system, name: "naplater", limit: 1)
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
        Assertion(process: 1, entry: ["AssertionId": 7, "AssertType": "X", "AssertLevel": 0]) == nil
      )
      let entry: [String: Any] = ["AssertionId": 7, "AssertType": "X", "AssertLevel": 255]
      #expect(
        Assertion(process: 1, entry: entry) == Assertion(id: 7, process: 1, type: "X", name: ""))
    }

    /// Another program holds something, and is found under its name until it ends.
    @Test func findsWhatAnotherProgramHolds() async throws {
      let process = Process()
      process.executableURL = URL(filePath: "/usr/bin/caffeinate")
      process.arguments = ["-i", "/bin/cat"]
      let input = Pipe()
      process.standardInput = input
      process.standardOutput = FileHandle.nullDevice
      try process.run()
      let assertions = SystemAssertions()
      let holder = {
        Holder.all(in: assertions.list() ?? [], besides: getpid(), owner: Owners.owner)
          .first { $0.name == "caffeinate" && $0.reasons.contains("Until cat ends") }
      }
      try await wait { holder() != nil }
      #expect(holder()?.since != nil)
      try input.fileHandleForWriting.close()
      try await wait { holder() == nil }
    }

    @Test func seesAProcessEnd() async throws {
      let process = Process()
      process.executableURL = URL(filePath: "/bin/cat")
      let input = Pipe()
      process.standardInput = input
      try process.run()
      let around = SystemSurroundings()
      var ended = 0
      around.watch(process.processIdentifier) { ended += 1 }
      #expect(ended == 0)
      try input.fileHandleForWriting.close()
      try await wait { ended == 1 }
      around.watch(process.processIdentifier) { ended += 1 }
      #expect(ended == 2)
      around.watch(nil) { ended += 1 }
      #expect(ended == 2)
    }

    private func wait(_ condition: () -> Bool) async throws {
      let start = ContinuousClock.now
      while !condition() {
        try #require(ContinuousClock.now - start < .seconds(60))
        try await Task.sleep(for: .milliseconds(20))
      }
    }

    /// Only looks. Holding the lid would change how this Mac sleeps, see `LidJobTests`.
    @Test func seesTheLidAsTheKernelDoes() throws {
      let process = Process()
      process.executableURL = URL(filePath: "/usr/sbin/ioreg")
      process.arguments = ["-r", "-d", "1", "-c", "IOPMrootDomain"]
      let pipe = Pipe()
      process.standardOutput = pipe
      try process.run()
      let text = String(
        decoding: try pipe.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
      process.waitUntilExit()
      let lid = SystemLid()
      let job = SystemLidJob(
        program: SystemTests.program, folder: URL(filePath: "/tmp/naplater-none"),
        letGo: {}, label: "none")
      #expect(job.hasLid == text.contains("\"AppleClamshellState\""))
      #expect(lid.facts.isClosed == text.contains("\"AppleClamshellState\" = Yes"))
      #expect(lid.facts.power == SystemSurroundings().power)
    }

    @Test func readsTheMountedImages() async throws {
      let answer = """
        <plist version="1.0"><dict><key>images</key><array><dict>
        <key>writeable</key><false/><key>system-entities</key><array>
        <dict><key>dev-entry</key><string>/dev/disk4</string></dict>
        <dict><key>mount-point</key><string>/Volumes/naplater</string></dict>
        </array></dict><dict/></array></dict></plist>
        """
      #expect(
        DiskImages.images(in: Data(answer.utf8)) == [
          MountedImage(isWritable: false, places: ["/Volumes/naplater"]),
          MountedImage(isWritable: true, places: []),
        ])
      #expect(DiskImages.images(in: Data("nonsense".utf8)).isEmpty)
      await DiskImages.eject([])
    }

    @Test func installsInTheirPlace() async throws {
      let folder = URL(filePath: "/tmp/naplater-\(UUID().uuidString.prefix(8))")
      defer { try? FileManager.default.removeItem(at: folder) }
      let bundle = folder.appending(path: "image/naplater.app")
      let place = folder.appending(path: "Applications")
      for folder in [bundle, place] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      }
      try Data("new".utf8).write(to: bundle.appending(path: "version"))
      let installed = try await DiskImages.install(bundle, in: place)
      #expect(
        try String(contentsOf: installed.appending(path: "version"), encoding: .utf8) == "new")
      #expect(try FileManager.default.contentsOfDirectory(atPath: place.path) == ["naplater.app"])
      await #expect(throws: (any Error).self) {
        try await DiskImages.install(folder.appending(path: "nothing.app"), in: place)
      }
      #expect(try FileManager.default.contentsOfDirectory(atPath: place.path) == ["naplater.app"])
    }

    /// As a virtual Mac with macOS 27.3 answered, with the password off and at once.
    @Test func believesALockOnlyWhenThePasswordCounts() {
      let now = Date(timeIntervalSince1970: 1_798_408_876)
      func isLocked(_ time: Int?) -> Bool {
        var session: [String: Any] = ["CGSSessionScreenIsLocked": 1]
        session["CGSSessionScreenLockedTime"] = time
        return SystemLid.isLocked(session, at: now)
      }
      #expect(isLocked(1_798_408_876) && isLocked(1_798_400_000))
      #expect(!isLocked(3_945_892_511))
      #expect(!isLocked(1_798_408_876 + 300))
      #expect(!isLocked(nil))
      #expect(!SystemLid.isLocked([:], at: now))
    }

    @Test func readsWhenThePasswordIsAskedFor() async {
      let start = "2026-12-27 18:48:23.787 sysadminctl[57374:1626986] "
      #expect(SystemLidJob.lock(start + "screenLock delay is immediate") == .atOnce)
      #expect(SystemLidJob.lock(start + "screenLock delay is 300 seconds") == .later)
      #expect(SystemLidJob.lock(start + "screenLock is off") == .later)
      #expect(SystemLidJob.lock(start + "Unknown state for screenLock (x)") == .unknown)
      let job = SystemLidJob(
        program: SystemTests.program, folder: URL(filePath: "/tmp/naplater-none"),
        letGo: {}, label: "none")
      #expect(await job.lock() != .asking)
    }

    /// As macOS 15 and 27 answered for accounts with and without a password.
    @Test func knowsAPasswordOnlyFromFileVault() {
      let usual = [";ShadowHash;HASHLIST:<x>", ";SecureToken;", ";Kerberosv5;;a@LKDC:SHA1.0"]
      #expect(SystemLid.protection(authorities: usual, isEncrypted: true) == .password)
      #expect(SystemLid.protection(authorities: usual, isEncrypted: false) == .unknown)
      #expect(SystemLid.protection(authorities: [usual[0]], isEncrypted: true) == .unknown)
      #expect(SystemLid.protection(authorities: [], isEncrypted: true) == .none)
      #expect(SystemLid.protection(authorities: nil, isEncrypted: true) == .unknown)
    }

    @Test func doesNotWaitForAnFdesetupThatHangs() throws {
      let folder = URL(filePath: "/tmp/naplater-\(UUID().uuidString.prefix(8))")
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      defer { try? FileManager.default.removeItem(at: folder) }
      func stand(in script: String) throws -> URL {
        let file = folder.appending(path: "fdesetup\(script.count)")
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path())
        return file
      }
      #expect(SystemLid.isEncrypted(asking: try stand(in: "echo true"), within: 5) == true)
      #expect(SystemLid.isEncrypted(asking: try stand(in: "echo false"), within: 5) == false)
      let start = ContinuousClock.now
      #expect(SystemLid.isEncrypted(asking: try stand(in: "exec sleep 60"), within: 1) == nil)
      #expect(
        SystemLid.isEncrypted(asking: try stand(in: "echo true; exec sleep 60"), within: 1) == nil)
      #expect(ContinuousClock.now - start < .seconds(10))
    }

    /// The questions about a watch and about the account have no end of their own.
    @Test func doesNotWaitForAQuestionThatHangs() {
      let start = ContinuousClock.now
      #expect(SystemLid.bounded(within: 0.2) { 5 } == 5)
      #expect(SystemLid.bounded(within: 0.3) { Thread.sleep(forTimeInterval: 30) } == nil)
      #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func endsASlowSettingOfItsOwn() async {
      let start = ContinuousClock.now
      let lock = await SystemLidJob.setting(
        URL(filePath: "/bin/sleep"), ["60"], within: .milliseconds(300))
      #expect(lock == .unknown && ContinuousClock.now - start < .seconds(10))
    }

    @Test func readsTheMakerOfAConnectedDisplay() {
      let apple: [String: Any] = [
        "DisplayAttributes": ["ProductAttributes": ["LegacyManufacturerID": 19501, "ProductID": 7]]
      ]
      let wanted = SystemLid.ConnectedDisplay(maker: 19501, model: 7)
      #expect(SystemLid.ConnectedDisplay(apple) == wanted)
      #expect(
        SystemLid.ConnectedDisplay(["DisplayVendorID": 19501, "DisplayProductID": 7]) == wanted)
      #expect(SystemLid.ConnectedDisplay([:]) == nil)
    }

    @Test func readsTheBattery() {
      let battery: [String: Any] = [
        "Type": "InternalBattery", "Is Present": true, "Current Capacity": 40, "Max Capacity": 80,
        "Power Source State": "Battery Power",
      ]
      #expect(Power(description: battery) == Power(isOnBattery: true, level: 50))
      #expect(Power(description: battery.merging(["Type": "UPS"]) { $1 }) == nil)
      #expect(Power(description: battery.merging(["Max Capacity": 0]) { $1 }) == nil)
      #expect(Power(description: [:]) == nil)
      let charging = battery.merging(["Power Source State": "AC Power"]) { $1 }
      #expect(Power(description: charging)?.isOnBattery == false)
    }

    @Test func readsWhatDriversHold() {
      let entry: [String: Any] = [
        "ID": 5, "Level": 255, "Assertions": 1, "Owner": "com.example.disk",
      ]
      #expect(Assertion(driver: entry)?.processName == "kernel")
      #expect(Assertion(driver: entry.merging(["Level": 0]) { $1 }) == nil)
      #expect(Assertion(driver: entry.merging(["Assertions": 0x100]) { $1 }) == nil)
      #expect(
        Assertion(driver: entry.merging(["Assertions": 0x20]) { $1 })?.type
          == Assertion.Kind.display.rawValue)
      #expect(Assertion(driver: [:]) == nil)
    }

    @Test func findsTheApplicationOfAHelper() {
      let helper = "/Applications/A.app/Contents/Frameworks/B.app/Contents/MacOS/B Helper"
      #expect(Owners.owner(at: helper) == Owner(name: "A", bundle: "/Applications/A.app"))
      #expect(Owners.owner(at: "/usr/bin/make") == Owner(name: "make", bundle: nil))
      #expect(Owners.owner(of: getpid())?.name.isEmpty == false)
      #expect(Owners.owner(of: -5) == nil)
      let finder = Owners.owner(at: "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder")
      #expect(finder.name == "Finder")
    }

    @Test func seesTheApplicationsThatAreOpen() {
      let programs = SystemPrograms()
      #expect(programs.open.allSatisfy { !$0.choice.name.isEmpty && $0.process != nil })
      #expect(programs.icon(of: "com.apple.finder") != nil)
      #expect(programs.icon(of: "no.such.application") == nil)
      #expect(!SystemSurroundings().running.isEmpty)
    }

    @Test func knowsWhereTheKeysAre() throws {
      let french = try #require(KeyboardMap.named("com.apple.keylayout.French"))
      #expect(french.character(for: 0) == "q")
      let shortcut = Shortcut(keyCode: 0, character: "a", modifiers: [.command])
      #expect(shortcut.keyCode(in: french) == 12)
      #expect(shortcut.label == "⌘A")
    }

    @Test func knowsTheKeysOfTheSystem() {
      let on: [String: Any] = [
        "kHISymbolicHotKeyCode": 49, "kHISymbolicHotKeyModifiers": 256,
        "kHISymbolicHotKeyEnabled": true,
      ]
      let off = on.merging(["kHISymbolicHotKeyEnabled": false]) { $1 }
      #expect(Keys.enabled(in: [on, off, [:]]) == [Keys(code: 49, modifiers: 256)])
      #expect(CarbonHotKeys.carbon([.command]) == 256)
      #expect(
        CarbonHotKeys.carbon([.command, .control, .option, .shift]) == 256 | 4096 | 2048 | 512)
    }

    /// With keys that no keyboard of a Mac has together, so that nobody misses them for that moment.
    @Test func aShortcutThatIsTakenIsRefused() throws {
      let keys = CarbonHotKeys()
      let shortcut = Shortcut(
        keyCode: 90, character: nil, modifiers: [.command, .control, .option, .shift])
      let first = try keys.register(shortcut) {}.get()
      #expect(throws: ShortcutProblem.usedByApplication) { try keys.register(shortcut) {}.get() }
      first.release()
      try keys.register(shortcut) {}.get().release()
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

    static var program: URL {
      Bundle(for: Marker.self).bundleURL.deletingLastPathComponent().appending(path: "naplater")
    }

    private func run(_ arguments: [String]) throws -> (status: Int32, output: String) {
      let process = Process()
      process.executableURL = Self.program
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
      // Without the words of launchd it must not touch the lid, and no file.
      let foreign = "/tmp/io.github.umpty.naplater.lid.json"
      for words in [[], ["1"], ["plan.json"], ["/tmp/plan"], [foreign], [foreign, "x"]] {
        #expect(try run(["lid-guard"] + words).status == 2)
      }
    }
  }
}

private final class Marker {}
