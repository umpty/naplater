package import Foundation

/// One moment on both clocks: the one on the wall, which people and time zones change, and the one that only goes on.
package struct Moment: Sendable, Equatable {
  package var date: Date
  /// Seconds since the Mac started, asleep or not.
  package var uptime: TimeInterval

  package init(date: Date, uptime: TimeInterval) {
    self.date = date
    self.uptime = uptime
  }
}

/// One run of a program.
package struct Program: Sendable, Hashable {
  package let process: Int32
  package let name: String

  package init(process: Int32, name: String) {
    self.process = process
    self.name = name
  }
}

/// How long the user wants the Mac to stay awake.
package enum Length: Sendable, Hashable {
  case endless
  case seconds(Int)
  case until(Date)
  /// Until it quits.
  case program(Program)

  package static let choices: [Length] = [15, 30, 60, 120, 180, 240, 360, 480].map {
    .seconds($0 * 60)
  }

  package func end(from now: Moment) -> End {
    switch self {
    case .endless: .never
    case .seconds(let count): .uptime(now.uptime + TimeInterval(count))
    case .until(let date): .date(date)
    case .program(let program): .program(program)
    }
  }
}

/// When it is over. Two hours stay two hours when the clock is changed, and six o'clock stays six o'clock.
package enum End: Sendable, Hashable {
  case never
  case uptime(TimeInterval)
  case date(Date)
  case program(Program)

  /// Seconds that are left, or nothing when there is no end.
  package func timeLeft(at now: Moment) -> TimeInterval? {
    switch self {
    case .never, .program: nil
    case .uptime(let end): end - now.uptime
    case .date(let end): end.timeIntervalSince(now.date)
    }
  }

  package func date(at now: Moment) -> Date? {
    timeLeft(at: now).map { now.date.addingTimeInterval($0) }
  }
}
