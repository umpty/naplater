import Foundation
import NaplaterCore
import OSLog

/// The process of the guard: watches the application, and lets go of the lid whatever ends one of them.
@MainActor
package final class LidProcess {
  private let guardian: LidGuard
  private let around = SystemSurroundings()
  private let machine = SystemLid()
  private var sources: [any DispatchSourceProtocol] = []

  private let file: URL
  private let mail: Mail

  /// Nothing when this is not the word that `SystemLidJob` starts it with. Without a plan it lets go of the lid, because
  /// the one before may have held it, and ends.
  package init?(_ words: [String], socket: ControlSocket) {
    guard words.count == 1, words[0].hasPrefix("/"), words[0].hasSuffix(".json") else {
      return nil
    }
    file = URL(filePath: words[0])
    let mail = Mail(socket: socket)
    self.mail = mail
    guard let plan = Self.plan(in: file) else { exit(machine.hold(false) ? 0 : 1) }
    guardian = LidGuard(
      plan, machine: machine, clock: SystemClock(), tell: { mail.send($0) },
      // launchd starts it again after anything but 0.
      finish: { mail.finish(with: $0 ? 0 : 1) })
    around.watch(plan.application) { [guardian] in guardian.end(.gone) }
    listenToSignals()
    watchProgram()
  }

  private static let longestPlan = 4096

  private static func plan(in file: URL) -> LidPlan? {
    guard let data = try? Data(contentsOf: file), data.count <= longestPlan,
      let plan = try? JSONDecoder().decode(LidPlan.self, from: data), plan.isValid
    else { return nil }
    return plan
  }

  package func start() { guardian.start() }

  /// launchd and the shell end it this way, and the application says so that there is another plan.
  private func listenToSignals() {
    for number in [SIGTERM, SIGINT, SIGHUP] {
      listen(to: number) { [guardian] in guardian.end(.stopped) }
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
  private func watchProgram() {
    guard let program = Bundle.main.executableURL else { return }
    let path = program.path(percentEncoded: false)
    // Moving the application changes its folder and not the program in it.
    for path in [path, Owners.owner(at: path).bundle].compactMap(\.self) {
      let descriptor = unsafe open(path, O_EVTONLY | O_CLOEXEC)
      guard descriptor >= 0 else { continue }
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

/// Messages to the application, in their order. It may be the one that hangs, so nothing here waits for it for long.
@MainActor
private final class Mail {
  private static let patience = Duration.seconds(3)
  private let socket: ControlSocket
  private var last: Task<Void, Never>?

  init(socket: ControlSocket) { self.socket = socket }

  func send(_ news: LidNews) {
    last = Task { [socket, last] in
      await last?.value
      await Self.send(news, to: socket)
    }
  }

  @concurrent private static func send(_ news: LidNews, to socket: ControlSocket) async {
    _ = try? socket.send(Request(.lidNews(news)))
  }

  /// The lid counts again by now, so there is time to say why.
  func finish(with status: Int32) {
    Task {
      await last?.value
      exit(status)
    }
    Task {
      try? await Task.sleep(for: Self.patience)
      exit(status)
    }
  }
}
