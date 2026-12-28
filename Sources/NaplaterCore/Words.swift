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

  package static func time(_ date: Date) -> String {
    date.formatted(date: .omitted, time: .shortened)
  }

  /// How things are, in one line. Nothing when it is simply off.
  @MainActor
  package static func state(of keeper: Keeper) -> String? {
    switch keeper.state {
    case .off: return nil
    case .low: return "Battery is low"
    case .unconfirmed: return "Not confirmed by macOS"
    case .awake(.program(let program), _): return "Until \(program.name.shown) quits"
    case .awake(_, let words):
      guard let left = keeper.timeLeft, let end = keeper.endDate else { return words ?? "Awake" }
      return "\(words.map { "\($0), until" } ?? "Until") \(time(end)), \(countdown(left)) left"
    }
  }

  /// What there is to say about the closed lid, which is nothing when all is well.
  package static func lid(_ lid: Lid) -> String? {
    if lid.isStarting { return "Starting" }
    if lid.isWanted, !lid.isHeld { return "Not confirmed. Turn it off and on" }
    if lid.isWanted, lid.lock == .later {
      return "Will sleep: password is not asked immediately"
    }
    if lid.isWanted, lid.lock == .never { return "Will sleep: account has no password" }
    if lid.isWanted, lid.lock == .unsure { return "Will sleep: turn on FileVault first" }
    if lid.isWanted, lid.lock == .watch { return "Will sleep: a watch unlocks this Mac" }
    if lid.isWanted, lid.lock == .unknown { return "Will sleep unless the Mac locks at once" }
    return lid.note.map { note in
      ([note.words] + [note.date.map(time)].compactMap(\.self)).joined(separator: ", ")
    }
  }

  /// When something began: the time today, with the day before that.
  package static func since(_ start: Date, now: Date, _ calendar: Calendar = .current) -> String {
    calendar.isDate(start, inSameDayAs: now)
      ? "since \(time(start))"
      : "since \(start.formatted(.dateTime.day().month().hour().minute()))"
  }

  /// Why something else keeps the Mac awake, and since when.
  package static func holder(_ holder: Holder, now: Date) -> String {
    let what = holder.reasons.isEmpty && holder.keepsDisplay ? ["Display"] : holder.reasons
    let text = (what + [holder.since.map { since($0, now: now) }].compactMap(\.self))
      .joined(separator: ", ")
    // A name such as `com.apple.pci` is not a sentence.
    let first = text.prefix(while: { $0 != " " && $0 != "," })
    if first.contains(".") { return text }
    return text.prefix(1).uppercased() + text.dropFirst()
  }

  package static func length(_ length: Length) -> String {
    switch length {
    case .endless: return "Without End"
    case .until(let date): return "Until \(time(date))"
    case .program(let program): return "Until \(program.name.shown) Quits"
    case .seconds(let seconds):
      let minutes = seconds / minute
      if minutes < hour { return "\(minutes) Minutes" }
      return minutes == hour ? "1 Hour" : "\(minutes / hour) Hours"
    }
  }
}
