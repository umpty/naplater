package import AppKit
import NaplaterCore
package import SwiftUI

/// Asks for a time of today, or of tomorrow when it has passed.
package struct UntilView: View {
  private let now: Date
  private let choose: (Date) -> Void
  @State private var time: Date

  package init(now: Date, choose: @escaping (Date) -> Void) {
    self.now = now
    self.choose = choose
    let calendar = Calendar.autoupdatingCurrent
    time = calendar.dateInterval(of: .hour, for: now)?.end ?? now
  }

  /// The next moment that the clock shows the hour and minute of `time`.
  package static func next(_ time: Date, after now: Date, _ calendar: Calendar) -> Date {
    let parts = calendar.dateComponents([.hour, .minute], from: time)
    return calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime) ?? now
  }

  private var end: Date { Self.next(time, after: now, .autoupdatingCurrent) }

  package var body: some View {
    HStack(spacing: Theme.Space.medium) {
      DatePicker("Until", selection: $time, displayedComponents: .hourAndMinute)
        .datePickerStyle(.stepperField).fixedSize()
      Text(Calendar.autoupdatingCurrent.isDate(end, inSameDayAs: now) ? "Today" : "Tomorrow")
        .foregroundStyle(.secondary)
      Spacer(minLength: 0)
      Button("Keep Awake") { choose(end) }.keyboardShortcut(.defaultAction)
    }
    .font(.system(size: Theme.Text.body))
    .padding(Theme.Space.large)
    .frame(minWidth: Theme.Size.untilWidth)
  }
}

@MainActor
package final class UntilWindow {
  package let window: NSWindow

  package init(now: Date, choose: @escaping (Date) -> Void) {
    let window = NSWindow()
    let view = UntilView(now: now) { [weak window] in
      window?.close()
      choose($0)
    }
    let content = NSHostingController(rootView: view)
    content.sizingOptions = .preferredContentSize
    window.contentViewController = content
    window.title = "Keep Awake Until"
    window.styleMask = [.titled, .closable]
    window.isReleasedWhenClosed = false
    self.window = window
  }
}
