import Foundation
import NaplaterCore
import Testing

struct ScheduleTests {
  static func calendar(_ zone: String = "Europe/Amsterdam") throws -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: zone))
    return calendar
  }

  /// Moments as `2026-03-29 01:30` in the time zone of the calendar.
  static func date(_ text: String, _ calendar: Calendar) throws -> Date {
    let parts = text.split { "- :".contains($0) }.compactMap { Int($0) }
    return try #require(
      calendar.date(
        from: DateComponents(
          year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4])))
  }

  @Test func isOnInItsHours() throws {
    let calendar = try Self.calendar()
    // The 1st of June 2026 is a Monday.
    let schedule = Schedule(days: [2], start: 9 * 60, end: 17 * 60)
    let start = try Self.date("2026-06-01 09:00", calendar)
    let end = try Self.date("2026-06-01 17:00", calendar)
    #expect(schedule.state(at: start - 1, calendar) == .off(until: start))
    #expect(schedule.state(at: start, calendar) == .on(until: end))
    #expect(schedule.state(at: end - 1, calendar) == .on(until: end))
    #expect(schedule.state(at: end, calendar) == .off(until: start + 7 * 86_400))
  }

  @Test func goesOnAfterMidnight() throws {
    let calendar = try Self.calendar()
    // Friday night belongs to Friday, also on Saturday morning.
    let schedule = Schedule(days: [6], start: 22 * 60, end: 2 * 60)
    let end = try Self.date("2026-06-06 02:00", calendar)
    #expect(schedule.state(at: end - 3600, calendar) == .on(until: end))
    #expect(schedule.state(at: end - 86_400 - 3600, calendar) != .on(until: end - 86_400))
    #expect(
      schedule.state(at: end, calendar)
        == .off(until: try Self.date("2026-06-12 22:00", calendar)))
  }

  @Test func theSameHourIsAWholeDay() throws {
    let calendar = try Self.calendar()
    let schedule = Schedule(days: [2], start: 8 * 60, end: 8 * 60)
    let start = try Self.date("2026-06-01 08:00", calendar)
    #expect(schedule.state(at: start, calendar) == .on(until: start + 86_400))
  }

  @Test func daysWithoutAGapAreOne() throws {
    let calendar = try Self.calendar()
    let start = try Self.date("2026-06-01 00:00", calendar)
    let week = Schedule(days: Set(1...7), start: 0, end: 0)
    #expect(week.state(at: start + 5000, calendar) == .on(until: nil))
    let two = Schedule(days: [2, 3], start: 0, end: 0)
    #expect(two.state(at: start + 5000, calendar) == .on(until: start + 2 * 86_400))
  }

  @Test func withoutDaysItIsNeverOn() throws {
    let calendar = try Self.calendar()
    #expect(
      Schedule(days: [], start: 0, end: 60).state(at: Date(), calendar) == .off(until: nil))
  }

  @Test func followsSummerTime() throws {
    let calendar = try Self.calendar()
    // The clock goes from 02:00 to 03:00 on the 29th of March 2026, a Sunday, and back on the 25th of October.
    let night = Schedule(days: [7], start: 23 * 60, end: 6 * 60)
    let spring = try Self.date("2026-03-28 23:00", calendar)
    #expect(night.state(at: spring, calendar) == .on(until: spring + 6 * 3600))
    let autumn = try Self.date("2026-10-24 23:00", calendar)
    #expect(night.state(at: autumn, calendar) == .on(until: autumn + 8 * 3600))
    let missing = Schedule(days: [1], start: 2 * 60 + 30, end: 4 * 60)
    #expect(
      missing.state(at: try Self.date("2026-03-29 03:30", calendar), calendar)
        == .on(until: try Self.date("2026-03-29 04:00", calendar)))
  }

  @Test func aWeekThatBeginsOnMondayChangesNothing() throws {
    var calendar = try Self.calendar()
    let monday = try Self.date("2026-06-01 10:00", calendar)
    let schedule = Schedule(days: [2], start: 9 * 60, end: 17 * 60)
    calendar.firstWeekday = 2
    #expect(schedule.state(at: monday, calendar) == .on(until: monday + 7 * 3600))
    #expect(schedule.state(at: monday + 86_400, calendar) != .on(until: monday + 31 * 3600))
  }

  /// Compares with walking through the week minute by minute.
  @Test func agreesWithACountOfEveryMinute() throws {
    let calendar = try Self.calendar()
    var random = SystemRandomNumberGenerator()
    for _ in 0..<20 {
      let schedule = Schedule(
        days: Set((1...7).filter { _ in Bool.random(using: &random) }),
        start: .random(in: 0..<1440, using: &random), end: .random(in: 0..<1440, using: &random))
      let from = try Self.date("2026-06-01 00:00", calendar)
      for minute in stride(from: 0, to: 7 * 1440, by: 13) {
        let now = minute % 1440
        let day = (minute / 1440 + 1) % 7 + 1
        let before = (day + 5) % 7 + 1
        let isOvernight = schedule.end <= schedule.start
        let expected =
          schedule.days.contains(day) && now >= schedule.start
          && (isOvernight || now < schedule.end)
          || isOvernight && schedule.days.contains(before) && now < schedule.end
        let state = schedule.state(at: from + Double(minute) * 60, calendar)
        var isOn = false
        if case .on = state { isOn = true }
        #expect(isOn == expected, "\(schedule) at minute \(minute)")
      }
    }
  }
}
