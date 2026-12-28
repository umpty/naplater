package import Foundation

/// What is known about a process besides its number.
package struct Owner: Sendable, Equatable {
  package let name: String
  /// Where its application lies, when it is part of one.
  package let bundle: String?

  package init(name: String, bundle: String?) {
    self.name = name
    self.bundle = bundle
  }
}

/// Something that keeps the Mac awake, in words.
package struct Holder: Sendable, Equatable {
  package let name: String
  package let reasons: [String]
  package let since: Date?
  /// Where the application lies that gives it a picture.
  package let bundle: String?
  package let keepsDisplay: Bool

  /// The types that keep a Mac or its display from sleeping. The others only concern disks, networks and moments in
  /// which the Mac is awake with a dark display.
  private static let system: Set = [
    Assertion.Kind.system.rawValue, "PreventSystemSleep", "NoIdleSleepAssertion",
    "InternalPreventSleep",
  ]
  private static let display: Set = [
    Assertion.Kind.display.rawValue, "NoDisplaySleepAssertion", activity,
  ]
  private static let activity = "UserIsActive"

  /// Everything in `list` besides `own`, one entry for each program, those that started first at the top. What
  /// anybody who uses the Mac causes comes last.
  package static func all(
    in list: [Assertion], besides own: Int32, owner: (Int32) -> Owner?
  ) -> [Holder] {
    var groups: [String: [(assertion: Assertion, owner: Owner)]] = [:]
    var use: [Assertion] = []
    for assertion in list where assertion.process != own && assertion.client != own {
      guard system.contains(assertion.type) || display.contains(assertion.type) else { continue }
      if isUse(assertion) {
        use.append(assertion)
        continue
      }
      let process = assertion.client ?? assertion.process
      let known =
        part(assertion.processName).map { Owner(name: $0, bundle: nil) }
        ?? owner(process)
        ?? Owner(name: assertion.processName, bundle: nil)
      let name = known.name.shown.isEmpty ? "Process \(process)" : known.name.shown
      groups[known.bundle ?? name, default: []].append(
        (assertion, Owner(name: name, bundle: known.bundle)))
    }
    let programs = groups.values.compactMap { entries -> Holder? in
      guard let owner = entries.first?.owner else { return nil }
      return Holder(entries.map(\.assertion), owner: owner)
    }
    .sorted { ($0.since ?? .distantPast, $0.name) < ($1.since ?? .distantPast, $1.name) }
    guard !use.isEmpty else { return programs }
    return programs + [
      Holder(
        name: "Mac in Use", reasons: ["Display is on"], since: use.compactMap(\.started).min(),
        bundle: nil, keepsDisplay: true)
    ]
  }

  private init(name: String, reasons: [String], since: Date?, bundle: String?, keepsDisplay: Bool) {
    self.name = name
    self.reasons = reasons
    self.since = since
    self.bundle = bundle
    self.keepsDisplay = keepsDisplay
  }

  private init(_ assertions: [Assertion], owner: Owner) {
    let said = Set(assertions.compactMap(Self.reason))
    self.init(
      name: owner.name, reasons: said.sorted(), since: assertions.compactMap(\.started).min(),
      bundle: owner.bundle, keepsDisplay: assertions.contains { Self.display.contains($0.type) })
  }

  /// The display is on because somebody uses the Mac, which is no program.
  private static func isUse(_ assertion: Assertion) -> Bool {
    assertion.type == activity && ["WindowServer", "hidd"].contains(assertion.processName)
      || assertion.processName == "powerd" && assertion.name.contains("while display is on")
  }

  /// Parts of macOS under the names people know them by.
  private static func part(_ process: String) -> String? {
    switch process {
    case "backupd", "backupd-helper": "Time Machine"
    case "bluetoothd": "Bluetooth"
    case "sharingd", "useractivityd": "Handoff and AirDrop"
    case "softwareupdated", "SoftwareUpdateNotificationManager": "Software Update"
    case "screensharingd", "ScreensharingAgent": "Screen Sharing"
    case "photoanalysisd", "photolibraryd": "Photos"
    case "mds", "mds_stores", "mdworker_shared": "Spotlight"
    case "powerd": "macOS"
    case "rcd": "Media Keys"
    case Assertion.sleepSetting: "Setting of macOS"
    case "kernel": "Driver"
    default: nil
    }
  }

  private static func reason(_ assertion: Assertion) -> String? {
    if assertion.resources.contains(where: { $0.hasPrefix("audio-in") }) { return "Microphone" }
    if assertion.resources.contains(where: { $0.hasPrefix("audio-out") }) { return "Sound" }
    if assertion.name.lowercased().hasSuffix(".playback") { return "Sound" }
    if assertion.processName == Assertion.sleepSetting { return "Sleep is switched off" }
    if assertion.processName == "backupd" { return "Backup" }
    // No driver says why, but its name can be looked up.
    if assertion.processName == "kernel" { return assertion.name.nonEmpty?.shown }
    if assertion.processName == "caffeinate" { return caffeinate(assertion.details) }
    if assertion.name.hasPrefix("NSURLSession") { return "Network" }
    for text in [assertion.reason, assertion.name] where isForPeople(text) {
      return text.hasSuffix(".") ? String(text.dropLast()).shown : text.shown
    }
    return nil
  }

  /// `caffeinate` names the command that it waits for in a text of its own.
  private static func caffeinate(_ details: String) -> String {
    guard let start = details.range(of: "on behalf of '"),
      let end = details[start.upperBound...].firstIndex(of: "'")
    else { return "Command" }
    let command = details[start.upperBound..<end].split(separator: "/").last ?? "command"
    return "Until \(String(command).shown) ends"
  }

  /// Longer ones are numbers of something.
  private static let longestWord = 24

  /// Names such as `com.apple.BTStack` say nothing to anybody.
  private static func isForPeople(_ text: String) -> Bool {
    let words = text.split(separator: " ")
    return words.count > 1
      && !words.contains { $0.contains("::") || $0.hasPrefix("com.") || $0.count > longestWord }
  }
}

extension String {
  private static let longest = 48

  fileprivate var nonEmpty: String? { isEmpty ? nil : self }

  /// Fit to stand in one line of a menu, whoever wrote it: no control or invisible characters, and not too long.
  package var shown: String {
    let kept = unicodeScalars.filter {
      switch $0.properties.generalCategory {
      case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate,
        .unassigned:
        false
      default: true
      }
    }
    let text = String(String.UnicodeScalarView(kept)).split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
    return text.count > Self.longest ? "\(text.prefix(Self.longest - 1))…" : text
  }
}
