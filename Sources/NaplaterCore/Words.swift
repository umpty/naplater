package import Foundation

/// How times are written.
package enum Words {
  private static let minute = 60
  private static let hour = 60

  /// Whole minutes, rounded up, so that it never says less than is left: `1h 42m`, `42m`, `<1m`.
  package static func countdown(_ seconds: TimeInterval) -> String {
    let minutes = Int((max(0, seconds) / TimeInterval(minute)).rounded(.up))
    if seconds < TimeInterval(minute) { return "<1m" }
    if minutes < hour { return "\(minutes)m" }
    return minutes % hour == 0 ? "\(minutes / hour)h" : "\(minutes / hour)h \(minutes % hour)m"
  }

  /// Seconds until `countdown` says something else.
  package static func nextChange(_ seconds: TimeInterval) -> TimeInterval {
    let rest = seconds.truncatingRemainder(dividingBy: TimeInterval(minute))
    return max(1, rest == 0 ? TimeInterval(minute) : rest)
  }

  package static func length(_ length: Length) -> String {
    switch length {
    case .endless: return "Without End"
    case .until: return "Until"
    case .seconds(let seconds):
      let minutes = seconds / minute
      if minutes < hour { return "\(minutes) Minutes" }
      return minutes == hour ? "1 Hour" : "\(minutes / hour) Hours"
    }
  }
}
