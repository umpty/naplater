package import Foundation

/// Hours on some days of the week. One that ends before it starts goes on into the next day.
package struct Schedule: Sendable, Hashable, Codable, Identifiable {
  package static let minutesPerDay = 1440
  /// Days that are looked at from today on. What goes on for longer has no end.
  private static let reach = 8

  package let id: UUID
  /// As `Calendar` counts them: 1 is Sunday.
  package var days: Set<Int>
  /// Minutes since midnight.
  package var start: Int
  package var end: Int

  package init(id: UUID = UUID(), days: Set<Int>, start: Int, end: Int) {
    self.id = id
    self.days = days
    self.start = start
    self.end = end
  }

  package var isValid: Bool {
    days.isSubset(of: Set(1...7)) && 0..<Self.minutesPerDay ~= start
      && 0..<Self.minutesPerDay ~= end
  }

  /// When it is on, from yesterday to next week, with what touches put together.
  private func spans(around date: Date, _ calendar: Calendar) -> [DateInterval] {
    let today = calendar.startOfDay(for: date)
    var spans: [DateInterval] = []
    for offset in -1...Self.reach {
      guard let day = calendar.date(byAdding: .day, value: offset, to: today),
        days.contains(calendar.component(.weekday, from: day)),
        let next = calendar.date(byAdding: .day, value: 1, to: day),
        let first = moment(start, on: day, calendar),
        let last = moment(end, on: end > start ? day : next, calendar), last > first
      else { continue }
      if let before = spans.last, first <= before.end {
        spans[spans.count - 1] = DateInterval(start: before.start, end: max(before.end, last))
      } else {
        spans.append(DateInterval(start: first, end: last))
      }
    }
    return spans
  }

  private func moment(_ minutes: Int, on day: Date, _ calendar: Calendar) -> Date? {
    calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
  }

  package enum State: Equatable, Sendable {
    /// On until this moment, or for ever when it leaves no gap.
    case on(until: Date?)
    /// Off until this moment, or for ever when it has no days.
    case off(until: Date?)
  }

  package func state(at date: Date, _ calendar: Calendar) -> State {
    let spans = spans(around: date, calendar)
    if let now = spans.first(where: { $0.start <= date && date < $0.end }) {
      let horizon = calendar.date(
        byAdding: .day, value: Self.reach - 1, to: calendar.startOfDay(for: date))
      return .on(until: horizon.map { now.end >= $0 } == true ? nil : now.end)
    }
    return .off(until: spans.first { $0.start > date }?.start)
  }
}
