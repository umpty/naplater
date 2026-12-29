import AppKit
import NaplaterCore
import NaplaterSystem

@main
enum Program {
  static let version = "0.1.0"
  private static let startLimit = Duration.seconds(15)
  private static let checkLimit = Duration.seconds(6)
  private static let attemptInterval = Duration.milliseconds(50)

  private enum Status: Int32 {
    case success = 0
    case failure = 1
    case wrongUsage = 2
  }

  private struct Failure: Error { let text: String }

  /// launchd names every application that macOS opens. A script has no terminal either, and must not start a second
  /// copy, which would end the first.
  private static var isOpenedByMacOS: Bool {
    let name = ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] ?? ""
    return getppid() == 1 && name.hasPrefix("application.io.github.umpty.naplater.")
  }

  /// Opened by macOS it is the application, typed or called the command.
  @MainActor
  static func main() {
    let arguments = Array(CommandLine.arguments.dropFirst())
    if arguments.first == SystemLidJob.word { return guardLid(Array(arguments.dropFirst())) }
    if arguments.isEmpty, isOpenedByMacOS { return start() }
    do {
      let (command, options) = try Command.parse(
        arguments, now: Date(), .autoupdatingCurrent)
      try run(command, options)
    } catch let mistake as Command.Mistake {
      end("naplater: \(mistake.text)\n\(Command.usage)", .wrongUsage)
    } catch let failure as Failure {
      end("naplater: \(failure.text)", .failure)
    } catch {
      end("naplater: \(error.localizedDescription)", .failure)
    }
  }

  @MainActor
  private static func run(_ command: Command, _ options: Command.Options) throws {
    var isRequired = true
    let wish: Request.Wish
    switch command {
    case .help: return end(Command.usage, .success)
    case .version: return end(version, .success)
    case .status, .off:
      wish = command == .off ? .off : .report
      isRequired = false
    case .on(.seconds(let count)): wish = .seconds(count)
    case .on(.until(let date)): wish = .until(date)
    case .turnOn, .on: wish = .on
    case .waitFor(let process):
      guard SystemSurroundings.exists(process) else {
        throw Failure(text: "there is no process \(process)")
      }
      wish = .process(process)
    }
    var report = try send(Request(wish, withLid: options.withLid), starts: isRequired)
    if let problem = report?.problem { throw Failure(text: problem) }
    if options.withLid {
      report = try waitForLid()
    } else if report?.isChecking == true {
      // Not for long: what stays unknown is not promised.
      report = try wait(checkLimit) { $0.isChecking != true } ?? report
    }
    guard let list = SystemAssertions().list() else {
      throw Failure(text: "macOS does not say what keeps the Mac awake")
    }
    let isListed = report.map { report in list.contains { $0.process == report.process } }
    let others = Holder.all(in: list, besides: report?.process ?? getpid(), owner: Owners.owner)
    let answer = Answer(report: report, others: command == .status ? others : [], now: Date())
    try write("\(options.isJSON ? answer.json() : answer.text)\n", to: .standardOutput)
    // The word of the application is not enough: the list has to say the same.
    let isAwake = report?.state == .awake
    guard report?.state != .unconfirmed, isListed ?? false == isAwake else {
      throw Failure(text: "macOS does not confirm this")
    }
    if isRequired, !isAwake { throw Failure(text: "the Mac is not kept awake") }
    if options.withLid, report?.withLid != true {
      throw Failure(text: "the Mac will sleep when its lid is closed")
    }
  }

  /// The guard needs a moment to start.
  @MainActor
  private static func waitForLid() throws -> Report {
    if let report = try wait(startLimit, until: { $0.isLidSettled }) { return report }
    throw Failure(text: "the Mac still sleeps when its lid is closed")
  }

  /// Looks again and again at what the last report asked, and says nothing when it did not come to an end.
  @MainActor
  private static func wait(_ limit: Duration, until done: (Report) -> Bool) throws -> Report? {
    let end = ContinuousClock.now + limit
    while ContinuousClock.now < end {
      if let report = try send(Request(.look), starts: false), done(report) { return report }
      Thread.sleep(forTimeInterval: attemptInterval / .seconds(1))
    }
    return nil
  }

  /// What launchd starts for as long as the lid may close without sleep.
  @MainActor
  private static func guardLid(_ words: [String]) {
    guard let process = LidProcess(words, socket: .standard) else {
      return end("naplater: \(SystemLidJob.word) is not for people", .wrongUsage)
    }
    process.start()
    withExtendedLifetime(process) { CFRunLoopRun() }
  }

  /// Nothing when the application does not run and does not have to.
  @MainActor
  private static func send(_ request: Request, starts: Bool) throws -> Report? {
    do {
      return try ControlSocket.standard.send(request)
    } catch ControlProblem.notRunning {
      guard starts else { return nil }
    } catch ControlProblem.failed(let text) {
      throw Failure(text: text)
    }
    try openApplication()
    let limit = ContinuousClock.now + startLimit
    while ContinuousClock.now < limit {
      do {
        return try ControlSocket.standard.send(request)
      } catch ControlProblem.notRunning {
        Thread.sleep(forTimeInterval: attemptInterval / .seconds(1))
      } catch ControlProblem.failed(let text) {
        throw Failure(text: text)
      }
    }
    throw Failure(text: "naplater did not start")
  }

  private static func openApplication() throws {
    guard let program = Bundle.main.executableURL?.resolvingSymlinksInPath(),
      case let path = program.path(percentEncoded: false),
      let bundle = Owners.owner(at: path).bundle
    else { throw Failure(text: "this command is not inside of naplater.app, so it cannot open it") }
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/open")
    process.arguments = ["-g", bundle]
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw Failure(text: "naplater cannot be opened, is somebody logged in at the screen?")
    }
  }

  private static func write(_ text: String, to output: FileHandle) throws {
    try output.write(contentsOf: Data(text.utf8))
  }

  private static func end(_ text: String, _ status: Status) {
    do {
      try write("\(text)\n", to: status == .success ? .standardOutput : .standardError)
    } catch {
      exit(Status.failure.rawValue)
    }
    exit(status.rawValue)
  }

  @MainActor
  private static func start() {
    let delegate = ApplicationDelegate()
    let application = NSApplication.shared
    application.setActivationPolicy(.accessory)
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
  }
}
