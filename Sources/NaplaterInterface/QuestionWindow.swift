package import AppKit
import SwiftUI

private struct QuestionView: View {
  let question: String
  let yes: String
  let no: String?
  let answer: (Bool) -> Void

  var body: some View {
    VStack(spacing: Theme.Space.large) {
      Image(nsImage: NSApplication.shared.applicationIconImage).resizable()
        .frame(width: Theme.Size.mark, height: Theme.Size.mark).accessibilityHidden(true)
      Text(question).font(.system(size: Theme.Text.body, weight: .semibold))
        .multilineTextAlignment(.center)
      HStack(spacing: Theme.Space.small) {
        if let no { Button(no) { answer(false) }.keyboardShortcut(.cancelAction) }
        Button(yes) { answer(true) }.keyboardShortcut(.defaultAction)
      }
    }
    .padding(Theme.Space.wide)
    .frame(minWidth: Theme.Size.untilWidth)
  }
}

/// One question with one or two answers, beside everything else that goes on.
@MainActor
package final class QuestionWindow {
  package let window: NSWindow

  package init(
    _ question: String, yes: String, no: String? = nil, agreed: @escaping () -> Void
  ) {
    let window = NSWindow()
    let content = NSHostingController(
      rootView: QuestionView(question: question, yes: yes, no: no) { [weak window] isAgreed in
        window?.close()
        if isAgreed { agreed() }
      })
    content.sizingOptions = .preferredContentSize
    window.contentViewController = content
    window.title = "naplater"
    window.styleMask = [.titled, .closable]
    window.isReleasedWhenClosed = false
    self.window = window
  }

  package func present() {
    window.centerWhenHidden()
    window.present()
  }
}
