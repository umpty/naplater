import Foundation
import NaplaterCore
import Testing

struct HolderTests {
  private static let start = Date(timeIntervalSince1970: 1_800_000_000)

  private func assertion(
    _ process: Int32, _ processName: String, _ name: String = "x",
    type: String = "PreventUserIdleSystemSleep", after seconds: TimeInterval = 0
  ) -> Assertion {
    var assertion = Assertion(
      id: 1, process: process, type: type, name: name, started: Self.start + seconds)
    assertion.processName = processName
    return assertion
  }

  private func all(_ list: [Assertion], _ owners: [Int32: Owner] = [:]) -> [Holder] {
    Holder.all(in: list, besides: 1) { owners[$0] }
  }

  @Test func putsOneProgramOnOneLine() {
    let music = Owner(name: "Music", bundle: "/Music.app")
    var sound = assertion(526, "coreaudiod", "com.apple.audio.preventuseridlesleep", after: 5)
    sound.client = 88
    sound.resources = ["audio-out", "output"]
    let list = [sound, assertion(88, "Music", "com.apple.Music.playback")]
    let holders = all(list, [88: music, 526: Owner(name: "coreaudiod", bundle: nil)])
    #expect(holders.map(\.name) == ["Music"])
    #expect(holders[0].reasons == ["Sound"])
    #expect(holders[0].since == Self.start)
    #expect(holders[0].bundle == "/Music.app")
  }

  @Test func whoUsesTheMacComesLast() {
    let holders = all([
      assertion(356, "powerd", "Powerd - Prevent sleep while display is on"),
      assertion(413, "WindowServer", "com.apple.iohideventsystem", type: "UserIsActive"),
      assertion(9, "bluetoothd", "com.apple.BTStack", after: 60),
    ])
    #expect(holders.map(\.name) == ["Bluetooth", "Mac in Use"])
  }

  @Test func readsTextForPeopleOnly() {
    var reasoned = assertion(10, "a")
    reasoned.reason = "Copying files."
    let holders = all([
      reasoned, assertion(11, "b", "com.example.thing", after: 1),
      assertion(12, "c", "Exporting a film", type: "NoDisplaySleepAssertion", after: 2),
    ])
    #expect(holders.map(\.reasons) == [["Copying files"], [], ["Exporting a film"]])
    #expect(holders.map(\.keepsDisplay) == [false, false, true])
    #expect(Words.holder(holders[1], now: Self.start + 1).hasPrefix("Since "))
  }

  @Test func namesDrivers() {
    let holders = all([assertion(0, "kernel", "com.example.driver"), assertion(0, "kernel", "")])
    #expect(holders.map(\.name) == ["Driver"] && holders[0].reasons == ["com.example.driver"])
  }

  @Test func showsADriverNameAsItIs() {
    let name = "com.apple.pci.hostBridge.preventSleep"
    let holders = all([assertion(0, "kernel", name)])
    #expect(Words.holder(holders[0], now: Self.start).hasPrefix(name))
  }

  @Test func leavesOutNumbers() {
    let number = "ACCE1D86-013F-42A8-92CE-71E0604F7C11"
    #expect(all([assertion(9, "cloudd", "NSURLSessionTask \(number)")])[0].reasons == ["Network"])
    #expect(all([assertion(9, "x", "Task \(number)")])[0].reasons.isEmpty)
  }

  @Test func namesTheCommandOfCaffeinate() {
    var waiting = assertion(10, "caffeinate", "caffeinate command-line tool")
    waiting.details = "caffeinate asserting on behalf of '/usr/bin/make' (pid 48473)"
    #expect(all([waiting])[0].reasons == ["Until make ends"])
    waiting.details = "caffeinate asserting for 300 secs"
    #expect(all([waiting])[0].reasons == ["Command"])
    waiting.details = "on behalf of '"
    #expect(all([waiting])[0].reasons == ["Command"])
  }

  @Test func leavesOutItselfAndWhatKeepsNothingAwake() {
    var forUs = assertion(20, "helper")
    forUs.client = 1
    #expect(all([assertion(1, "naplater"), forUs]).isEmpty)
    #expect(all([assertion(30, "a", type: "PreventDiskIdle")]).isEmpty)
  }

  @Test func aHostileNameStaysOnItsLine() {
    let name = "Evil\n\u{202e}\u{200b}app" + String(repeating: "!", count: 900)
    let holder = all([assertion(40, name)])[0]
    #expect(holder.name.count == 48)
    #expect(holder.name.hasPrefix("Evilapp!") || holder.name.hasPrefix("Evil app!"))
    #expect(all([assertion(41, "\u{200b}")])[0].name == "Process 41")
  }

  @Test func showsWhatPreventsAllSleep() {
    let list = [
      assertion(0, Assertion.sleepSetting, ""),
      assertion(50, "helper", "Installing", type: "InternalPreventSleep"),
    ]
    #expect(all(list).map(\.name) == ["Setting of macOS", "helper"])
    #expect(all(list)[0].reasons == ["Sleep is switched off"])
  }
}
