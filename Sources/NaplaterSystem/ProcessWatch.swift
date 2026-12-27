import Foundation

/// Tells when one process ends.
@MainActor
final class ProcessWatch {
  private var process: (any DispatchSourceProcess)?

  /// Calls `ended` once, or at once when the process is not there. Replaces the process before it.
  func watch(_ process: Int32?, ended: @escaping @MainActor () -> Void) {
    self.process?.cancel()
    self.process = nil
    guard let process else { return }
    let source = DispatchSource.makeProcessSource(
      identifier: process, eventMask: .exit, queue: .main)
    let end = { @MainActor [weak self, weak source] in
      guard let self, let source, self.process === source else { return }
      source.cancel()
      self.process = nil
      ended()
    }
    source.setEventHandler { MainActor.assumeIsolated(end) }
    self.process = source
    source.resume()
    if !SystemSurroundings.exists(process) { end() }
  }
}
