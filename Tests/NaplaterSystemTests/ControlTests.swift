import Foundation
import NaplaterCore
import NaplaterSystem
import Testing

extension RealMac {
  /// The command and an application that only answers, in a home of their own.
  @MainActor
  @Suite(.serialized)
  struct ControlTests {
    private static let report = """
      {"process":1,"scope":"mac","withLid":false,"isLidSettled":true,"state":"off"}
      """

    private final class Home {
      /// Short, because the path of a socket may have 103 bytes.
      let folder = URL(filePath: "/tmp/naplater-\(UUID().uuidString.prefix(8))")
      var socket: ControlSocket {
        ControlSocket(
          path: folder.appending(path: "Library/Application Support/Naplater/control")
            .path(percentEncoded: false))
      }
      deinit { try? FileManager.default.removeItem(at: folder) }
    }

    private func reply(_ text: String = report) throws -> Report {
      try JSONDecoder().decode(Report.self, from: Data(text.utf8))
    }

    private func run(_ arguments: [String], _ home: Home) async throws
      -> (status: Int32, output: String, errors: String)
    {
      try FileManager.default.createDirectory(at: home.folder, withIntermediateDirectories: true)
      let process = Process()
      process.executableURL = SystemTests.program
      process.arguments = arguments
      process.environment = ["CFFIXED_USER_HOME": home.folder.path(percentEncoded: false)]
      let files = ["out", "errors"].map { home.folder.appending(path: $0) }
      for file in files { try Data().write(to: file) }
      process.standardInput = FileHandle.nullDevice
      process.standardOutput = try FileHandle(forWritingTo: files[0])
      process.standardError = try FileHandle(forWritingTo: files[1])
      try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
        process.terminationHandler = { _ in done.resume() }
        do { try process.run() } catch { done.resume(throwing: error) }
      }
      let texts = try files.map { String(decoding: try Data(contentsOf: $0), as: UTF8.self) }
      return (process.terminationStatus, texts[0], texts[1])
    }

    @Test func saysHowThingsAreWithoutTheApplication() async throws {
      let home = Home()
      let status = try await run(["status"], home)
      #expect(status.status == 0)
      #expect(status.output.hasPrefix("Off\n"))
      #expect(try await run(["off"], home).output == "Off\n")
      let json = try await run(["status", "--json"], home)
      #expect(json.output.contains("\"isRunning\":false"))
    }

    /// As in a script, in cron, or through ssh. A second application would end the first.
    @Test func withoutATerminalItIsStillACommand() async throws {
      let home = Home()
      var asked: [Request.Wish] = []
      let off = try reply()
      let server = try ControlServer(home.socket) {
        asked.append($0.wish)
        return off
      }
      let answer = try await run([], home)
      #expect(answer.status == 0 && answer.output.hasPrefix("Off"))
      #expect(asked == [.report])
      withExtendedLifetime(server) {}
    }

    @Test func neverPromisesALidThatWillSleep() async throws {
      let home = Home()
      let words = "Will sleep: password is not asked immediately"
      let report = try reply(
        """
        {"process":\(getpid()),"scope":"mac","state":"awake","words":"Awake","withLid":false,
        "isLidSettled":true,"lidWords":"\(words)"}
        """)
      let assertions = SystemAssertions()
      let id = try assertions.hold(.system, name: "naplater", limit: 30)
      defer { assertions.release(id) }
      let server = try ControlServer(home.socket) { _ in report }
      let answer = try await run(["on", "--lid"], home)
      #expect(answer.status == 1)
      #expect(answer.output == "Awake\nWith the lid closed: w\(words.dropFirst())\n")
      #expect(answer.errors == "naplater: the Mac will sleep when its lid is closed\n")
      withExtendedLifetime(server) {}
    }

    /// The setting of the lock can have changed since the one before. The first report comes at once, and the command
    /// looks again without asking again.
    @Test func looksAgainBeforeItSaysWhatItPromises() async throws {
      let home = Home()
      let words = "Will sleep: password is not asked immediately"
      let first = try reply(
        """
        {"process":\(getpid()),"scope":"mac","state":"awake","words":"Awake","withLid":false,
        "isLidSettled":false,"isChecking":true}
        """)
      let last = try reply(
        """
        {"process":\(getpid()),"scope":"mac","state":"awake","words":"Awake","withLid":false,
        "isLidSettled":true,"isChecking":false,"lidWords":"\(words)"}
        """)
      var asked: [Request.Wish] = []
      let server = try ControlServer(home.socket) {
        asked.append($0.wish)
        return asked.count < 4 ? first : last
      }
      let assertions = SystemAssertions()
      let id = try assertions.hold(.system, name: "naplater", limit: 30)
      defer { assertions.release(id) }
      let answer = try await run(["status", "--json"], home)
      #expect(asked == [.report, .look, .look, .look])
      #expect(answer.output.contains("\"lid\":\"\(words)\""))
      withExtendedLifetime(server) {}
    }

    @Test func asksTheApplication() async throws {
      let home = Home()
      var asked: [Request.Wish] = []
      let off = try reply()
      let server = try ControlServer(home.socket) {
        asked.append($0.wish)
        return off
      }
      let result = try await run(["off"], home)
      #expect(result.status == 0 && result.output == "Off\n")
      // It was asked to stay awake and says that it is off, which is no success.
      let length = try await run(["2h"], home)
      #expect(length.status == 1)
      #expect(length.errors == "naplater: the Mac is not kept awake\n")
      #expect(asked == [.off, .seconds(7200)])
      withExtendedLifetime(server) {}
    }

    @Test func doesNotBelieveTheApplicationAlone() async throws {
      let home = Home()
      let words = "\"words\":\"Awake\""
      let awake = try reply(
        #"{"process":1,"scope":"mac","withLid":false,"isLidSettled":true,"state":"awake",\#(words)}"#
      )
      let server = try ControlServer(home.socket) { _ in awake }
      let result = try await run(["on"], home)
      #expect(result.status == 1)
      #expect(result.errors == "naplater: macOS does not confirm this\n")
      withExtendedLifetime(server) {}
    }

    /// As one that was opened a moment ago.
    @Test func waitsForAnApplicationThatIsBusy() async throws {
      let home = Home()
      let off = try reply()
      let server = try ControlServer(home.socket) { _ in
        Thread.sleep(forTimeInterval: 3)
        return off
      }
      let result = try await run(["off"], home)
      #expect(result.status == 0 && result.output == "Off\n")
      withExtendedLifetime(server) {}
    }

    @Test func passesOnWhatIsWrong() async throws {
      let home = Home()
      let refusal = try reply(
        #"{"process":1,"scope":"mac","withLid":false,"isLidSettled":true,"state":"off","problem":"This is no length"}"#
      )
      let server = try ControlServer(home.socket) { _ in refusal }
      let result = try await run(["2h"], home)
      #expect(result.status == 1 && result.errors == "naplater: This is no length\n")
      let gone = try await run(["while", "99999998"], home)
      #expect(gone.status == 1 && gone.errors == "naplater: there is no process 99999998\n")
      withExtendedLifetime(server) {}
    }

    @Test func onlyTheUserCanOpenIt() throws {
      let home = Home()
      let off = try reply()
      try FileManager.default.createDirectory(
        atPath: (home.socket.path as NSString).deletingLastPathComponent,
        withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
      let server = try ControlServer(home.socket) { _ in off }
      func mode(_ path: String) throws -> Int? {
        try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
      }
      #expect(try mode(home.socket.path) == 0o600)
      #expect(try mode((home.socket.path as NSString).deletingLastPathComponent) == 0o700)
      withExtendedLifetime(server) {}
    }

    @Test func survivesWhatIsNoRequest() async throws {
      let home = Home()
      let off = try reply()
      var asked = 0
      let server = try ControlServer(home.socket) { _ in
        asked += 1
        return off
      }
      let path = home.socket.path
      for junk in [
        Data(), Data("{}".utf8), Data([0, 255, 1]), Data(repeating: 65, count: 1_000_000),
        Data((String(repeating: " ", count: 20_000) + #"{"version":3,"wish":{"off":{}}}"#).utf8),
        Data(#"{"version":99,"wish":{"off":{}}}"#.utf8),
        Data(#"{"version":3,"wish":{"until":{"_0":1e999}}}"#.utf8),
      ] {
        await Self.send(junk, to: path)
      }
      #expect(asked == 0)
      #expect(try await run(["off"], home).status == 0)
      withExtendedLifetime(server) {}
    }

    /// The update from 0.1.0 rests on it: a command and an application of two versions neither understand nor answer each
    /// other, and the words say what to do.
    @Test func refusesAnotherVersion() async throws {
      #expect(Request.currentVersion == 3)
      let home = Home()
      let off = try reply()
      var asked = 0
      let server = try ControlServer(home.socket) { _ in
        asked += 1
        return off
      }
      for version in [2, 4, 0] {
        do {
          _ = try home.socket.send(Request(.report, version: version))
          Issue.record("version \(version) was answered")
        } catch ControlProblem.failed(let text) {
          #expect(text.contains("another version"), Comment(rawValue: text))
        }
      }
      #expect(asked == 0)
      #expect(try await run(["status"], home).status == 0)
      #expect(asked == 1)
      withExtendedLifetime(server) {}
    }

    @concurrent private static func send(_ data: Data, to path: String) async {
      let process = Process()
      process.executableURL = URL(filePath: "/usr/bin/nc")
      process.arguments = ["-U", path]
      let input = Pipe()
      process.standardInput = input
      process.standardOutput = FileHandle.nullDevice
      signal(SIGPIPE, SIG_IGN)
      guard (try? process.run()) != nil else { return }
      try? input.fileHandleForWriting.write(contentsOf: data)
      try? input.fileHandleForWriting.close()
      process.waitUntilExit()
    }

    @Test func aLongPathIsAnErrorAndNoCrash() {
      let socket = ControlSocket(path: "/tmp/" + String(repeating: "x", count: 300))
      #expect(throws: ControlProblem.self) { try socket.send(Request(.off)) }
      #expect(throws: ControlProblem.notRunning) {
        try ControlSocket(path: "/tmp/naplater-nobody").send(Request(.off))
      }
    }
  }
}
