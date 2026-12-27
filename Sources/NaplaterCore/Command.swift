package import Foundation

/// What somebody typed in a terminal.
package enum Command: Sendable, Equatable {
  case help
  case version
  case status
  case off
  /// For as long as Turn On lasts.
  case turnOn
  case on(Length)
  /// The number of a process, which has a name only when it is there.
  case waitFor(Int32)

  package struct Mistake: Error, Equatable {
    package let text: String
    package init(_ text: String) { self.text = text }
  }

  package static let usage = """
    USAGE: naplater [--lid] [--json] <2h | until 18:00 | while <pid> | on | off | status>

    2h, 90m, 1h30m   Keeps the Mac awake for that long
    until 18:00      Until that time, also as 6pm
    while <pid>      Until that process ends
    on               As Turn On in the menu
    off              Lets the Mac sleep
    status           Says how things are, and what else keeps the Mac awake

    --lid            Also with the lid closed
    --json           Answers as one JSON object
    --help, --version

    Example: make & naplater while $!

    Exit codes: 0 done, 1 failed or not confirmed by macOS, 2 wrong usage.
    """

  private static let words = ["until", "while", "on", "off", "status"]

  package struct Options: Sendable, Equatable {
    package fileprivate(set) var isJSON = false
    /// Also with the lid closed.
    package fileprivate(set) var withLid = false
  }

  package static func parse(
    _ arguments: [String], now: Date, _ calendar: Calendar
  ) throws(Mistake) -> (command: Command, options: Options) {
    var options = Options()
    var rest: ArraySlice<String> = []
    if arguments.contains(where: { $0 == "--help" || $0 == "-h" }) { return (.help, options) }
    if arguments.contains("--version") { return (.version, options) }
    for argument in arguments {
      switch argument {
      case "--json": options.isJSON = true
      case "--lid": options.withLid = true
      default:
        if argument.hasPrefix("-") { throw Mistake("unknown option \(argument.shown)") }
        rest.append(argument)
      }
    }
    guard let first = rest.popFirst() else {
      if options.withLid { throw Mistake("--lid needs a length, until, while or on") }
      return (.status, options)
    }
    let command: Command
    switch first {
    case "status": command = .status
    case "on": command = .turnOn
    case "off": command = .off
    case "until": command = .on(.until(try time(rest.popFirst(), now, calendar)))
    case "while": command = .waitFor(try process(rest.popFirst()))
    default: command = .on(try length(first))
    }
    if let extra = rest.first { throw Mistake("\(extra.shown) is one word too many") }
    if options.withLid, command == .status || command == .off {
      throw Mistake("--lid needs a length, until, while or on")
    }
    return (command, options)
  }

  private static let units: [Character: Int] = ["d": 86_400, "h": 3600, "m": 60, "s": 1]
  /// In seconds. Nobody means more than a year.
  package static let longest = 366 * 86_400

  private static func length(_ text: String) throws(Mistake) -> Length {
    if let near = nearest(text) {
      throw Mistake("unknown word \(text.shown), did you mean \(near)?")
    }
    if !text.isEmpty, text.allSatisfy(isDigit) {
      throw Mistake("\(text.shown) has no unit, write \(text.prefix(4))m or \(text.prefix(4))h")
    }
    let wrong = Mistake("\(text.shown) is no length such as 2h, 90m or 1h30m")
    var seconds = 0
    var digits = ""
    var smallest = Int.max
    for character in text {
      if isDigit(character) {
        digits.append(character)
      } else {
        guard let unit = units[character], unit < smallest, digits.count <= 8,
          let count = Int(digits)
        else { throw wrong }
        seconds += count * unit
        smallest = unit
        digits = ""
      }
    }
    guard digits.isEmpty, smallest != .max else { throw wrong }
    guard 1...longest ~= seconds else { throw Mistake("\(text.shown) is not between 1s and 366d") }
    return .seconds(seconds)
  }

  private static func isDigit(_ character: Character) -> Bool { ("0"..."9").contains(character) }

  /// The next moment that the clock shows this time.
  private static func time(
    _ text: String?, _ now: Date, _ calendar: Calendar
  ) throws(Mistake) -> Date {
    guard let text else { throw Mistake("until needs a time such as 18:00") }
    let wrong = Mistake("\(text.shown) is no time such as 18:00 or 6pm")
    var clock = text.lowercased()
    var half: String?
    if clock.hasSuffix("am") || clock.hasSuffix("pm") {
      half = String(clock.suffix(2))
      clock = String(clock.dropLast(2))
    }
    let parts = clock.split(separator: ":", omittingEmptySubsequences: false)
    guard (half == nil ? 2...2 : 1...2) ~= parts.count,
      parts.allSatisfy({ (1...2) ~= $0.count && $0.allSatisfy(isDigit) }),
      var hour = Int(parts[0]), let minute = parts.count == 2 ? Int(parts[1]) : 0,
      (half == nil ? 0...23 : 1...12) ~= hour, 0...59 ~= minute,
      parts.count == 1 || parts[1].count == 2
    else { throw wrong }
    if half != nil { hour = hour % 12 + (half == "pm" ? 12 : 0) }
    guard
      let date = calendar.nextDate(
        after: now, matching: DateComponents(hour: hour, minute: minute), matchingPolicy: .nextTime)
    else { throw wrong }
    return date
  }

  private static func process(_ text: String?) throws(Mistake) -> Int32 {
    guard let text else { throw Mistake("while needs the number of a process") }
    guard text.allSatisfy(isDigit), let process = Int32(text), process > 0 else {
      throw Mistake("\(text.shown) is no number of a process")
    }
    return process
  }

  private static func nearest(_ text: String) -> String? {
    guard text.count > 1, text.allSatisfy(\.isLetter) else { return nil }
    return words.map { ($0, distance(Array(text.lowercased().prefix(20)), Array($0))) }
      .filter { $0.1 <= 2 && $0.1 < $0.0.count }.min { $0.1 < $1.1 }?.0
  }

  private static func distance(_ first: [Character], _ second: [Character]) -> Int {
    var row = Array(0...second.count)
    for (i, left) in first.enumerated() {
      var diagonal = row[0]
      row[0] = i + 1
      for (j, right) in second.enumerated() {
        let above = row[j + 1]
        row[j + 1] = left == right ? diagonal : 1 + min(diagonal, above, row[j])
        diagonal = above
      }
    }
    return row[second.count]
  }
}
