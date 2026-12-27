/// What stays awake.
package enum Scope: String, Sendable, CaseIterable, Codable {
  case macAndDisplay
  case mac
  case display

  /// What macOS is asked to prevent. A display that is held on keeps the Mac awake too, until somebody turns it off.
  package var kinds: Set<Assertion.Kind> {
    switch self {
    case .macAndDisplay: [.system, .display]
    case .mac: [.system]
    case .display: [.display]
    }
  }

  package var label: String {
    switch self {
    case .macAndDisplay: "Mac and Display"
    case .mac: "Mac"
    case .display: "Display"
    }
  }
}
