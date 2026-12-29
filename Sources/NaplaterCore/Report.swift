package import Foundation

/// What the command asks of the application.
package struct Request: Sendable, Equatable, Codable {
  package enum Wish: Sendable, Equatable, Codable {
    case report
    /// What the last report asked, without asking again.
    case look
    case off
    /// As Turn On in the menu.
    case on
    case seconds(Int)
    case until(Date)
    case process(Int32)
    /// From the guard of the lid.
    case lidNews(LidNews)
  }

  /// Goes up when an older application would not understand the wish or a newer command not the answer.
  package static let currentVersion = 3

  package let version: Int
  package let wish: Wish
  /// Also with the lid closed. Only for a wish that turns it on.
  package let withLid: Bool

  /// What the guard says of itself is no question of a person, and turning off has nothing to promise.
  package var asksForLock: Bool {
    switch wish {
    case .off, .lidNews, .look: false
    case .report, .on, .seconds, .until, .process: true
    }
  }

  package init(_ wish: Wish, withLid: Bool = false, version: Int = currentVersion) {
    self.version = version
    self.wish = wish
    self.withLid = withLid
  }
}

/// What the application answers, read back from macOS.
package struct Report: Sendable, Equatable, Codable {
  package enum State: String, Sendable, Codable {
    case off
    case low
    case awake
    case unconfirmed
  }

  package let process: Int32
  package let state: State
  package let scope: Scope
  /// The guard holds the lid, and the Mac locks when it is closed.
  package let withLid: Bool
  /// What the menu says about the lid.
  package let lidWords: String?
  /// Nothing about the lid is still on its way.
  package let isLidSettled: Bool
  /// The setting of the lock is being read again, so `withLid` says nothing yet. Nothing for an older application.
  package let isChecking: Bool?
  package let until: Date?
  package let secondsLeft: Int?
  /// How things are, in one line.
  package let words: String?
  /// Why the wish was not granted.
  package let problem: String?

  @MainActor
  package init(_ keeper: Keeper, scope: Scope, problem: String? = nil) {
    process = getpid()
    self.scope = scope
    self.problem = problem
    state =
      switch keeper.state {
      case .off: .off
      case .low: .low
      case .awake: .awake
      case .unconfirmed: .unconfirmed
      }
    // What was known before the last question may be old.
    withLid = keeper.lid.isSure && !keeper.lid.isChecking
    lidWords = Words.lid(keeper.lid)
    isLidSettled = keeper.lid.isSettled
    isChecking = keeper.lid.isChecking
    until = keeper.endDate
    secondsLeft = keeper.timeLeft.map { Int($0.rounded(.up)) }
    words = Words.state(of: keeper)
  }
}

/// What the command prints.
package struct Answer: Sendable {
  /// Nothing when the application does not run.
  package let report: Report?
  package let others: [Holder]
  package let now: Date

  package init(report: Report?, others: [Holder], now: Date) {
    self.report = report
    self.others = others
    self.now = now
  }

  package var line: String {
    if report?.withLid == true { return "\(state), also with the lid closed" }
    guard report?.state == .awake, let words = report?.lidWords else { return state }
    return "\(state)\nWith the lid closed: \(words.prefix(1).lowercased() + words.dropFirst())"
  }

  private var state: String {
    guard let report else { return "Off" }
    guard let words = report.words, words != "Awake" else {
      return report.state == .awake ? "Awake" : "Off"
    }
    switch report.state {
    case .awake: return "Awake: \(words.prefix(1).lowercased() + words.dropFirst())"
    case .low: return "Off: \(words.prefix(1).lowercased() + words.dropFirst())"
    case .off, .unconfirmed: return words
    }
  }

  /// The line about naplater, and a table of everything else.
  package var text: String {
    let width = others.map(\.name.count).max() ?? 0
    let rows = others.map { holder in
      let room = String(repeating: " ", count: width - holder.name.count)
      return "\(holder.name)\(room)  \(Words.holder(holder, now: now))"
    }
    return ([line] + (rows.isEmpty ? [] : ["", "Also keeping awake:"]) + rows)
      .joined(separator: "\n")
  }

  private struct Document: Encodable {
    struct Other: Encodable {
      let name: String
      let reasons: [String]
      let since: Date?
      let keepsDisplay: Bool
    }

    let state: Report.State
    let isRunning: Bool
    let scope: Scope?
    let withLid: Bool
    let lid: String?
    let until: Date?
    let secondsLeft: Int?
    let reason: String?
    let others: [Other]
  }

  package func json() throws -> String {
    let document = Document(
      state: report?.state ?? .off, isRunning: report != nil, scope: report?.scope,
      withLid: report?.withLid ?? false, lid: report?.lidWords,
      until: report?.until, secondsLeft: report?.secondsLeft, reason: report?.words,
      others: others.map {
        .init(name: $0.name, reasons: $0.reasons, since: $0.since, keepsDisplay: $0.keepsDisplay)
      })
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return String(decoding: try encoder.encode(document), as: UTF8.self)
  }
}
