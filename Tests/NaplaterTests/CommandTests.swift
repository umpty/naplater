import Foundation
import NaplaterCore
import NaplaterInterface
import Testing

struct CommandTests {
  private func parse(_ words: String) throws -> Command {
    let calendar = try ScheduleTests.calendar()
    return try Command.parse(
      words.split(separator: " ").map(String.init),
      now: try ScheduleTests.date("2026-06-01 13:00", calendar), calendar
    ).command
  }

  @Test(arguments: [
    ("2h", 7200), ("90m", 5400), ("1h30m", 5400), ("1d", 86_400), ("45s", 45), ("366d", 31_622_400),
    ("1d2h3m4s", 93_784),
  ])
  func readsLengths(text: String, seconds: Int) throws {
    #expect(try parse(text) == .on(.seconds(seconds)))
  }

  @Test(arguments: [
    ("18:00", "2026-06-01 18:00"), ("6pm", "2026-06-01 18:00"), ("6:30PM", "2026-06-01 18:30"),
    ("12am", "2026-06-02 00:00"), ("12pm", "2026-06-02 12:00"), ("9:05", "2026-06-02 09:05"),
    ("13:00", "2026-06-02 13:00"), ("00:00", "2026-06-02 00:00"),
  ])
  func readsTimes(text: String, date: String) throws {
    let calendar = try ScheduleTests.calendar()
    #expect(try parse("until \(text)") == .on(.until(try ScheduleTests.date(date, calendar))))
  }

  @Test func readsTheOthers() throws {
    #expect(try parse("") == .status)
    #expect(try parse("on") == .turnOn)
    #expect(try parse("off --json") == .off)
    #expect(try parse("while 412") == .waitFor(412))
    #expect(try parse("nonsense --help") == .help)
    #expect(try parse("--version") == .version)
    let options = try Command.parse(["2h", "--lid"], now: Date(), .current).options
    #expect(options.withLid && !options.isJSON)
  }

  @Test(arguments: [
    "2", "h", "2h2h", "2m1h", "-2h", "0h", "0m", "2x", "2h3", "99999999999999999999h", "367d",
    "1.5h", "２h", "until", "until 25:00", "until 18", "until 18:60", "until 18:0", "until 13pm",
    "until 0am", "until pm", "until 1:2:3", "until ::", "while", "while make", "while 0",
    "while -1", "while 99999999999", "on on", "2h off", "stat", "--jsn", "--lid", "off --lid",
    "status --lid", "-x", "\u{202e}",
  ])
  func refusesTheRest(words: String) {
    #expect(throws: Command.Mistake.self) { try parse(words) }
  }

  @Test func helpsWithMistakes() {
    func text(_ words: String) -> String {
      do { return "\(try parse(words))" } catch { return (error as? Command.Mistake)?.text ?? "" }
    }
    #expect(text("statsu") == "unknown word statsu, did you mean status?")
    #expect(text("untxl 18:00") == "unknown word untxl, did you mean until?")
    #expect(text("90") == "90 has no unit, write 90m or 90h")
    #expect(!text("until \u{1b}[31mred").contains("\u{1b}"))
  }
}

@MainActor
struct AnswerTests {
  let stage = Stage()

  private func answer(_ wish: Request.Wish) -> (Application, Report) {
    let application = stage.application()
    return (application, application.answer(Request(wish)))
  }

  @Test func doesWhatTheCommandAsks() {
    let (application, report) = answer(.seconds(7200))
    #expect(report.state == .awake)
    #expect(report.secondsLeft == 7200)
    #expect(report.process == getpid())
    #expect(application.answer(Request(.until(stage.clock.now.date + 60))).secondsLeft == 60)
    #expect(application.answer(Request(.on)).until == nil)
    #expect(application.answer(Request(.report)).state == .awake)
    #expect(application.answer(Request(.off)).state == .off)
  }

  @Test(arguments: [
    Request.Wish.seconds(0), .seconds(-5), .seconds(.max), .until(.distantFuture),
    .until(.distantPast), .until(Date(timeIntervalSince1970: .infinity)), .process(4),
    .process(-1),
  ])
  func refusesWhatNoCommandSends(wish: Request.Wish) {
    let (_, report) = answer(wish)
    #expect(report.problem != nil)
    #expect(report.state == .off)
  }

  /// As the command does: the first report asks for the setting of the password again, and looking again waits.
  private func settled(_ application: Application, after wish: Request.Wish = .report) async throws
    -> Report
  {
    let first = application.answer(Request(wish))
    #expect(!first.withLid && first.isChecking == true)
    let start = ContinuousClock.now
    while true {
      let report = application.answer(Request(.look))
      if report.isLidSettled || !application.keeper.lid.isWanted { return report }
      try #require(ContinuousClock.now - start < .seconds(60))
      try await Task.sleep(for: .milliseconds(1))
    }
  }

  @Test func staysAwakeWithTheLidClosed() async throws {
    let application = stage.application()
    #expect(!application.answer(Request(.on, withLid: true)).withLid)
    _ = application.answer(Request(.lidNews(.held(5, plan: 1))))
    let report = try await settled(application)
    #expect(report.withLid)
    #expect(
      Answer(report: report, others: [], now: Date()).line == "Awake, also with the lid closed")
    // Another end keeps the lid, and says so when the setting was read again.
    #expect(try await settled(application, after: .seconds(10_800)).withLid)
    stage.lidJob.hasLid = false
    let problem = application.answer(Request(.on, withLid: true)).problem
    #expect(problem == "This Mac has no lid")
  }

  @Test(arguments: [Lid.Lock.later, .never, .unsure, .watch, .unknown])
  func neverPromisesTheLidWithoutTheLock(locks: Lid.Lock) async throws {
    let application = stage.application()
    stage.lidJob.locks = locks
    _ = application.answer(Request(.on, withLid: true))
    _ = application.answer(Request(.lidNews(.held(5, plan: 1))))
    let report = try await settled(application)
    #expect(!report.withLid)
    let answer = Answer(report: report, others: [], now: Date())
    #expect(answer.line.hasPrefix("Awake\nWith the lid closed: will sleep"))
    #expect(try answer.json().contains("\"withLid\":false"))
  }

  @Test func onLastsAsLongAsTurnOn() {
    let application = stage.application()
    application.settings.update { $0.onMinutes = 15 }
    #expect(application.answer(Request(.on)).secondsLeft == 900)
  }

  @Test func waitsForAProcess() {
    stage.programs.owners[412] = Owner(name: "make", bundle: nil)
    let (_, report) = answer(.process(412))
    #expect(report.words == "Until make quits")
    #expect(stage.around.watched == 412)
  }

  @Test func saysItInWords() throws {
    let (_, report) = answer(.seconds(6120))
    let now = stage.clock.now.date
    var music = Assertion(
      id: 1, process: 9, type: "PreventUserIdleSystemSleep", name: "a.playback", started: now)
    music.processName = "Music"
    let others = Holder.all(in: [music], besides: 1) { _ in nil }
    let answer = Answer(report: report, others: others, now: now)
    #expect(answer.line == "Awake: until \(Words.time(now + 6120)), 1h 42m left")
    #expect(answer.text.hasSuffix("Also keeping awake:\nMusic  Sound, since \(Words.time(now))"))
    let object = try #require(
      try JSONSerialization.jsonObject(with: Data(try answer.json().utf8)) as? [String: Any])
    #expect(object["state"] as? String == "awake")
    #expect(object["secondsLeft"] as? Int == 6120)
    #expect((object["others"] as? [[String: Any]])?.first?["name"] as? String == "Music")
    #expect(Answer(report: nil, others: [], now: now).text == "Off")
    #expect(try Answer(report: nil, others: [], now: now).json().contains("\"isRunning\":false"))
  }

  @Test func saysWhenItIsNotSure() {
    stage.assertions.refuses = [.system]
    #expect(
      Answer(report: answer(.on).1, others: [], now: Date()).line == "Not confirmed by macOS")
    stage.assertions.refuses = []
    #expect(Answer(report: answer(.on).1, others: [], now: Date()).line == "Awake")
  }
}
