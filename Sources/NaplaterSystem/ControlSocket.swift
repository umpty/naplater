package import Foundation
package import NaplaterCore

package enum ControlProblem: Error, Equatable {
  /// Nothing listens there.
  case notRunning
  case failed(String)
}

/// The place where the command and the application meet. Only the user can open it.
package struct ControlSocket: Sendable {
  fileprivate static let longestMessage = 16_384
  fileprivate static let patience: TimeInterval = 2
  /// An application that was just opened is not ready to answer yet.
  private static let answerLimit: TimeInterval = 15
  private static let backlog: Int32 = 8

  package let path: String

  package init(path: String) { self.path = path }

  package var folder: URL { URL(filePath: path).deletingLastPathComponent() }

  package static var standard: ControlSocket {
    let folder = URL.applicationSupportDirectory.appending(path: "Naplater")
    return ControlSocket(path: folder.appending(path: "control").path(percentEncoded: false))
  }

  /// Sends one wish and waits for the answer.
  package func send(_ request: Request) throws -> Report {
    let connection = try unsafe open { descriptor, address, size in
      unsafe connect(descriptor, address, size)
    }
    defer { close(connection) }
    try Self.write(JSONEncoder().encode(request), to: connection)
    shutdown(connection, SHUT_WR)
    Self.wait(Self.answerLimit, on: connection)
    guard let data = Self.read(from: connection, within: Self.answerLimit) else {
      throw ControlProblem.failed("naplater does not answer")
    }
    guard let report = try? JSONDecoder().decode(Report.self, from: data) else {
      throw ControlProblem.failed(
        "The naplater that runs has another version, quit it and open it again")
    }
    return report
  }

  /// Takes the place, also from a copy that is gone.
  fileprivate func listen() throws -> Int32 {
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o700], ofItemAtPath: folder.path(percentEncoded: false))
    unsafe unlink(path)
    let descriptor = try unsafe open { descriptor, address, size in
      unsafe bind(descriptor, address, size)
    }
    guard unsafe chmod(path, 0o600) == 0, Darwin.listen(descriptor, Self.backlog) == 0 else {
      let problem = Self.problem()
      close(descriptor)
      throw problem
    }
    return descriptor
  }

  private func open(
    _ use: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32
  ) throws -> Int32 {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
      throw ControlProblem.failed("The path \(path.shown) is too long for a socket")
    }
    // SAFETY: the length was checked, and the address began as zeros, so the path ends with one.
    withUnsafeMutableBytes(of: &address.sun_path) { unsafe $0.copyBytes(from: bytes) }
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw Self.problem() }
    Self.prepare(descriptor)
    // SAFETY: every socket address begins with the fields of `sockaddr`, and the size is that of the whole.
    let result = withUnsafePointer(to: &address) { pointer in
      unsafe pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        unsafe use(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard result == 0 else {
      let problem = Self.problem()
      close(descriptor)
      throw problem
    }
    return descriptor
  }

  private static func problem() -> ControlProblem {
    errno == ENOENT || errno == ECONNREFUSED
      ? .notRunning : .failed(unsafe String(cString: strerror(errno)))
  }

  /// No wait without an end, no signal when the other side is gone, and nothing for programs that are started.
  fileprivate static func prepare(_ descriptor: Int32) {
    var on: Int32 = 1
    // SAFETY: each option gets a value of its own type and size.
    unsafe setsockopt(
      descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    wait(patience, on: descriptor)
    _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
  }

  private static func wait(_ seconds: TimeInterval, on descriptor: Int32) {
    var limit = timeval(tv_sec: Int(seconds), tv_usec: 0)
    for option in [SO_RCVTIMEO, SO_SNDTIMEO] {
      // SAFETY: the option gets a value of its own type and size.
      unsafe setsockopt(
        descriptor, SOL_SOCKET, option, &limit, socklen_t(MemoryLayout<timeval>.size))
    }
  }

  /// Everything up to the end, or nothing when it is too long or takes too long.
  fileprivate static func read(
    from descriptor: Int32, within limit: TimeInterval = patience
  ) -> Data? {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    let start = ContinuousClock.now
    while ContinuousClock.now - start < .seconds(limit) {
      let count = unsafe Darwin.read(descriptor, &buffer, buffer.count)
      if count == 0 { return data }
      guard count > 0 else {
        if errno == EINTR { continue }
        return nil
      }
      data.append(contentsOf: buffer.prefix(count))
      if data.count > longestMessage { return nil }
    }
    return nil
  }

  fileprivate static func write(_ data: Data, to descriptor: Int32) throws {
    var rest = Array(data)[...]
    while !rest.isEmpty {
      let count = rest.withUnsafeBytes {
        unsafe Darwin.write(descriptor, $0.baseAddress, $0.count)
      }
      if count < 0, errno == EINTR { continue }
      guard count > 0 else { throw problem() }
      rest = rest.dropFirst(count)
    }
  }
}

/// Answers commands of the same user, one after the other. Waits without using the processor.
package final class ControlServer: Sendable {
  private let descriptor: Int32

  /// How long an answer may wait for something that `settled` is to say.
  private static let settleLimit: TimeInterval = 5
  private static let settleInterval: TimeInterval = 0.02

  /// `settled` gives the report that counts once what `answer` set going is done, and nothing before that. It is only
  /// waited for when the request asks for the lock.
  package init(
    _ socket: ControlSocket, answer: @escaping @MainActor @Sendable (Request) -> Report,
    settled: @escaping @MainActor @Sendable () -> Report? = { nil }
  ) throws {
    let descriptor = try socket.listen()
    self.descriptor = descriptor
    let thread = Thread { Self.serve(descriptor, answer, settled) }
    thread.name = "commands"
    thread.start()
  }

  deinit { shutdown(descriptor, SHUT_RDWR) }

  private static func serve(
    _ descriptor: Int32, _ answer: @escaping @MainActor @Sendable (Request) -> Report,
    _ settled: @escaping @MainActor @Sendable () -> Report?
  ) {
    while true {
      let connection = accept(descriptor, nil, nil)
      guard connection >= 0 else {
        if errno == EINTR || errno == ECONNABORTED { continue }
        close(descriptor)
        return
      }
      ControlSocket.prepare(connection)
      if isOurs(connection), let data = ControlSocket.read(from: connection),
        let request = try? JSONDecoder().decode(Request.self, from: data),
        request.version == Request.currentVersion,
        let reply = try? JSONEncoder().encode(
          Self.report(for: request, answer: answer, settled: settled))
      {
        try? ControlSocket.write(reply, to: connection)
      }
      close(connection)
    }
  }

  private static func report(
    for request: Request, answer: @escaping @MainActor @Sendable (Request) -> Report,
    settled: @escaping @MainActor @Sendable () -> Report?
  ) -> Report {
    let first = DispatchQueue.main.sync { answer(request) }
    guard request.asksForLock, first.problem == nil else { return first }
    let limit = ContinuousClock.now + .seconds(settleLimit)
    while ContinuousClock.now < limit {
      if let report = DispatchQueue.main.sync(execute: { settled() }) { return report }
      Thread.sleep(forTimeInterval: settleInterval)
    }
    return first
  }

  private static func isOurs(_ connection: Int32) -> Bool {
    var user = uid_t.max
    var group = gid_t.max
    // SAFETY: both numbers are written by the call.
    return unsafe getpeereid(connection, &user, &group) == 0 && user == getuid()
  }
}
