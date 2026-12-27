package import Foundation

/// What feeds the Mac. A Mac without a battery has none.
package struct Power: Sendable, Equatable {
  package var isOnBattery: Bool
  /// In percent.
  package var level: Int

  package init(isOnBattery: Bool, level: Int) {
    self.isOnBattery = isOnBattery
    self.level = level
  }
}

/// A program as it is chosen in the settings.
package struct ProgramChoice: Sendable, Hashable, Codable, Identifiable {
  package let id: String
  package let name: String

  package init(id: String, name: String) {
    self.id = id
    self.name = name
  }
}

/// What keeps the Mac awake without a click.
package struct Triggers: Sendable, Equatable {
  package var schedules: [Schedule] = []
  package var onAdapter = false
  package var onBattery = false
  package var programs: [ProgramChoice] = []

  package init() {}

  package enum Name: Sendable, Hashable {
    case schedule(UUID)
    case adapter
    case battery
    case program(String)
  }

  package struct Active: Sendable, Equatable {
    package let name: Name
    package let words: String
    package let end: Date?

    package init(name: Name, words: String, end: Date? = nil) {
      self.name = name
      self.words = words
      self.end = end
    }
  }

  /// Those that are on, and when the next schedule changes.
  package func active(
    at date: Date, _ calendar: Calendar, power: Power?, running: Set<String>
  ) -> (active: [Active], change: Date?) {
    var active: [Active] = []
    var changes: [Date] = []
    for schedule in schedules {
      switch schedule.state(at: date, calendar) {
      case .on(let end):
        active.append(Active(name: .schedule(schedule.id), words: "Schedule", end: end))
        if let end { changes.append(end) }
      case .off(let start): if let start { changes.append(start) }
      }
    }
    for program in programs where running.contains(program.id) {
      active.append(
        Active(name: .program(program.id), words: "While \(program.name.shown) runs"))
    }
    if onAdapter, power?.isOnBattery != true {
      active.append(Active(name: .adapter, words: "On power adapter"))
    }
    if onBattery, power?.isOnBattery == true {
      active.append(Active(name: .battery, words: "On battery"))
    }
    return (active, changes.min())
  }
}
