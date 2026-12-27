import Foundation
import Synchronization

/// Other programs, without holding up a thread. Waiting for one on the main thread would let the run loop go on.
enum Launch {
  private static let attemptInterval = Duration.milliseconds(5)
  private static let mostAttempts = 20

  /// The text is what the program says beside its output.
  static func run(_ program: URL, _ arguments: [String]) async throws -> (
    status: Int32, text: String
  ) {
    let (status, _, errors) = try await start(program, arguments)
    let text = String(decoding: errors, as: UTF8.self)
    return (status, text.trimmingCharacters(in: .whitespacesAndNewlines))
  }

  static func output(_ program: URL, _ arguments: [String]) async throws -> Data {
    try await start(program, arguments).output
  }

  /// Everything that comes out of one end of a program.
  private final class Listener: Sendable {
    let pipe = Pipe()
    private let state = Mutex((data: Data(), isDone: false))

    init() {
      pipe.fileHandleForReading.readabilityHandler = { [self] handle in
        let data = handle.availableData
        if data.isEmpty { handle.readabilityHandler = nil }
        state.withLock {
          $0.data.append(data)
          $0.isDone = data.isEmpty
        }
      }
    }

    /// The program can end before its last words were read.
    func finish() async throws -> Data {
      for _ in 0..<mostAttempts where !state.withLock({ $0.isDone }) {
        try await Task.sleep(for: attemptInterval)
      }
      pipe.fileHandleForReading.readabilityHandler = nil
      return state.withLock { $0.data }
    }
  }

  @concurrent private static func start(
    _ program: URL, _ arguments: [String]
  ) async throws -> (status: Int32, output: Data, errors: Data) {
    let process = Process()
    process.executableURL = program
    process.arguments = arguments
    let (output, errors) = (Listener(), Listener())
    process.standardOutput = output.pipe
    process.standardError = errors.pipe
    let status = try await withCheckedThrowingContinuation {
      (done: CheckedContinuation<Int32, any Error>) in
      process.terminationHandler = { done.resume(returning: $0.terminationStatus) }
      do { try process.run() } catch {
        process.terminationHandler = nil
        done.resume(throwing: error)
      }
    }
    return (status, try await output.finish(), try await errors.finish())
  }
}
