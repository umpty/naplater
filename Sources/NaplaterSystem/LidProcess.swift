import Foundation
import NaplaterCore
import OSLog

/// The process of the guard: watches the application, and lets go of the lid whatever ends one of them.
@MainActor
package final class LidProcess {
  private let guardian: LidGuard
  private let around = SystemSurroundings()
  private var sources: [any DispatchSourceProtocol] = []

  private let file: URL
  private let mail: Mail
  private let plan: LidPlan?

  /// Nothing when this is not the word that `SystemLidJob` starts it with.
  package init?(_ words: [String], socket: ControlSocket) {
    guard words.count == 1, words[0].hasPrefix("/") else { return nil }
    let file = URL(filePath: words[0]).standardizedFileURL
    // It removes its files in the end, so they have to be its own.
    guard file.deletingLastPathComponent().path == socket.folder.standardizedFileURL.path,
      file.lastPathComponent.hasPrefix(Self.prefix), file.pathExtension == "json"
    else { return nil }
    self.file = file
    let mail = Mail(socket: socket, files: LidFiles(plan: file))
    self.mail = mail
    let plan = Self.plan(in: file)
    self.plan = plan
    guardian = LidGuard(
      plan ?? .over, machine: SystemLid(), clock: SystemClock(),
      tell: { news in
        // One that launchd starts after this one was killed must not hold again.
        if case .ended(_, let number) = news, Self.plan(in: file)?.number == number {
          try? FileManager.default.removeItem(at: file)
        }
        mail.send(news)
      },
      finish: { mail.finish(isLetGo: $0) })
    listenToSignals()
  }

  private static let prefix = "io.github.umpty.naplater."
  private static let longestPlan = 4096

  private static func plan(in file: URL) -> LidPlan? {
    guard let data = try? Data(contentsOf: file), data.count <= longestPlan,
      let plan = try? JSONDecoder().decode(LidPlan.self, from: data), plan.isValid
    else { return nil }
    return plan
  }

  /// Without a plan it only lets go of the lid, because the one before may have held it.
  package func start() {
    guard let plan else { return guardian.end(.gone) }
    watch(plan)
    guardian.start()
  }

  private func watch(_ plan: LidPlan) {
    around.watch(plan.application) { [guardian] in guardian.end(.gone) }
    watchProgram(plan.program)
  }

  /// launchd and the shell end it this way, and the application says so that there is another plan.
  private func listenToSignals() {
    for number in [SIGTERM, SIGINT, SIGHUP] {
      listen(to: number) { [guardian, mail] in
        guardian.end(.stopped)
        mail.stop()
      }
    }
    listen(to: SIGUSR1) { [guardian, file] in
      if let plan = Self.plan(in: file) { guardian.follow(plan) } else { guardian.end(.gone) }
    }
  }

  private func listen(to number: Int32, _ action: @escaping @MainActor () -> Void) {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler { MainActor.assumeIsolated(action) }
    source.resume()
    sources.append(source)
  }

  /// An application that is moved to the bin or replaced goes on running, but nobody expects it to.
  private func watchProgram(_ path: String) {
    // Moving the application changes its folder and not the program in it.
    for path in [path, Owners.owner(at: path).bundle].compactMap(\.self) {
      let descriptor = unsafe open(path, O_EVTONLY | O_CLOEXEC)
      guard descriptor >= 0 else {
        guardian.end(.gone)
        continue
      }
      let source = DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: descriptor, eventMask: [.delete, .rename, .revoke], queue: .main)
      source.setEventHandler { [guardian] in
        MainActor.assumeIsolated { guardian.end(.gone) }
      }
      source.resume()
      sources.append(source)
    }
  }
}

extension LidPlan {
  /// For a guard that nobody wants any more.
  fileprivate static let over = LidPlan(
    number: none, application: 1, program: "/", limit: 0, deadline: nil)
}

/// What `SystemLidJob` made for the guard.
private struct LidFiles {
  let plan: URL

  private var job: URL { plan.deletingPathExtension().appendingPathExtension("plist") }
  private var program: URL {
    plan.deletingLastPathComponent().appending(path: SystemLidJob.name)
  }

  /// Leaves nothing behind, also when no application is there to do it. Not when that one wants another guard already.
  @MainActor
  func remove() {
    guard !FileManager.default.fileExists(atPath: plan.path(percentEncoded: false)) else { return }
    for file in [job, program] { try? FileManager.default.removeItem(at: file) }
    let launchctl = Process()
    launchctl.executableURL = URL(filePath: "/bin/launchctl")
    let label = plan.deletingPathExtension().lastPathComponent
    launchctl.arguments = ["bootout", "gui/\(getuid())/\(label)"]
    launchctl.standardError = FileHandle.nullDevice
    try? launchctl.run()
  }
}

/// Messages to the application, in their order. It may be the one that hangs, so nothing here waits for it for long.
@MainActor
private final class Mail {
  private static let patience = Duration.seconds(3)
  private let socket: ControlSocket
  private var last: Task<Void, Never>?

  private let files: LidFiles
  private var isFinished = false

  init(socket: ControlSocket, files: LidFiles) {
    self.socket = socket
    self.files = files
  }

  func send(_ news: LidNews) {
    last = Task { [socket, last] in
      await last?.value
      await Self.send(news, to: socket)
    }
  }

  @concurrent private static func send(_ news: LidNews, to socket: ControlSocket) async {
    _ = try? socket.send(Request(.lidNews(news)))
  }

  /// The lid counts again by now, so there is time to say why. When macOS did not take it back, launchd starts another
  /// guard after anything but 0.
  func finish(isLetGo: Bool) {
    guard isLetGo else {
      return end(after: last, status: 1)
    }
    // launchd forgets the job once it asked this process to end, which `stop` hears.
    let last = last
    end(
      after: Task {
        await last?.value
        isFinished = true
        files.remove()
        try? await Task.sleep(for: Self.patience)
      }, status: 0)
  }

  /// launchd wants the process to end.
  func stop() {
    if isFinished { exit(0) }
  }

  private func end(after last: Task<Void, Never>?, status: Int32) {
    Task {
      await last?.value
      exit(status)
    }
    Task {
      try? await Task.sleep(for: Self.patience * 2)
      exit(status)
    }
  }
}
