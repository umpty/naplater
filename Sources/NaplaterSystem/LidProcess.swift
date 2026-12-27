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

  /// Nothing when these are not the words that `SystemLidJob` starts it with.
  package init?(_ words: [String], socket: ControlSocket) {
    guard words.count == 3, let application = Int32(words[0]), application > 0,
      let limit = Int(words[1]), 0...100 ~= limit
    else { return nil }
    let deadline = TimeInterval(words[2])
    guard deadline?.isFinite ?? (words[2] == "-") else { return nil }
    let mail = Mail(socket: socket)
    guardian = LidGuard(
      limit: limit, deadline: deadline, machine: machine, clock: SystemClock(),
      tell: { mail.send($0) },
      // launchd starts it again after anything but 0.
      finish: { mail.finish(with: $0 ? 0 : 1) })
    around.watch(application) { [guardian] in guardian.end(.gone) }
    listenToSignals()
    watchProgram()
  }

  package func start() { guardian.start() }

  /// launchd and the shell ask this way. The answer is always to let go first.
  private func listenToSignals() {
    for number in [SIGTERM, SIGINT, SIGHUP] {
      signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
      source.setEventHandler { [machine] in
        MainActor.assumeIsolated {
          exit(machine.hold(false) ? 0 : 1)
        }
      }
      source.resume()
      sources.append(source)
    }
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
