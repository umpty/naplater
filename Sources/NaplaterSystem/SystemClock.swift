import AppKit
package import Foundation
package import NaplaterCore

/// The clocks of the Mac. Tells when somebody changed the one on the wall, and when the Mac wakes up.
@MainActor
package final class SystemClock: Clock {
  private static let slack = Duration.milliseconds(200)
  private let clock = ContinuousClock()
  private let start = ContinuousClock.now
  private var planned: Task<Void, Never>?
  private var observers: [Task<Void, Never>] = []
  package var jumped: () -> Void = {}

  package init() {
    observers = [
      watch(NotificationCenter.default, .NSSystemClockDidChange),
      watch(NotificationCenter.default, .NSSystemTimeZoneDidChange),
      watch(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification),
    ]
  }

  package var now: Moment {
    Moment(date: Date(), uptime: start.duration(to: clock.now) / .seconds(1))
  }

  package func call(after delay: TimeInterval?, _ action: @escaping @MainActor () -> Void) {
    planned?.cancel()
    planned = nil
    guard let delay else { return }
    let moment = clock.now + .seconds(max(0, delay))
    planned = Task { [clock] in
      try? await Task.sleep(until: moment, tolerance: Self.slack, clock: clock)
      if !Task.isCancelled { action() }
    }
  }

  private func watch(_ center: NotificationCenter, _ name: Notification.Name) -> Task<Void, Never> {
    Task { [weak self] in
      for await _ in center.notifications(named: name).map({ _ in 0 }) { self?.jumped() }
    }
  }
}
