import AppKit
import NaplaterCore
import NaplaterInterface
import NaplaterSystem
import Testing

private let soak = ProcessInfo.processInfo.environment["NAPLATER_SOAK"].flatMap(Double.init)

/// The whole application with the real macOS around it, for a long time and without a window on the screen.
@MainActor
struct SoakTests {
  private static let mostGrowth: Double = 8
  private static let warmUp: Double = 0.1

  /// Megabytes that belong to this process, as Activity Monitor counts them.
  private func footprint() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
      MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    // SAFETY: the count says how many numbers fit into `info`, and the call writes no more.
    _ = withUnsafeMutablePointer(to: &info) { pointer in
      unsafe pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        unsafe task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    return Double(info.phys_footprint) / 1_048_576
  }

  private func processorTime() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9
  }

  @Test(.enabled(if: soak != nil)) func memoryStaysFlat() async throws {
    let length = try #require(soak)
    var windows: [NSWindow] = []
    var host = Host(
      assertions: SystemAssertions(), clock: SystemClock(), around: SystemSurroundings(),
      lidJob: NoLid(), programs: SystemPrograms(), hotKeys: CarbonHotKeys(),
      login: SystemLoginItem(), defaults: NoStorage(), character: { _ in nil })
    host.present = { windows.append($0) }
    let application = Application(host)
    var looks = 0
    application.lookChanged = { _ in looks += 1 }
    application.start()
    application.menu.showSettings()
    let settings = try #require(windows.first)

    let (start, before) = (ContinuousClock.now, processorTime())
    var first: (seconds: Double, megabytes: Double)?
    var turn = 0
    while true {
      let seconds = (ContinuousClock.now - start) / .seconds(1)
      if first == nil, seconds >= length * Self.warmUp { first = (seconds, footprint()) }
      if seconds >= length { break }
      turn += 1
      application.menu.follow()
      if turn % 3 == 0 { application.menu.menuNeedsUpdate(application.menu.menu) }
      if turn % 5 == 0 {
        turn % 10 == 0
          ? application.keeper.turnOff()
          : application.keeper.turnOn(.seconds(.random(in: 60...7200)))
        application.selectSettings(turn % 10 == 0 ? .general : .triggers)
        application.settings.update { $0.showsCountdown.toggle() }
        settings.layoutIfNeeded()
        settings.contentView?.displayIfNeeded()
      }
      if turn % 10 == 0 {
        let other = Process()
        other.executableURL = URL(filePath: "/usr/bin/caffeinate")
        other.arguments = ["-i", "-t", "4"]
        try other.run()
      }
      if turn % 60 == 0 { print("\(Int(seconds)) s: \(footprint()) MB, \(processorTime()) s") }
      try await Task.sleep(for: .seconds(1))
    }
    application.keeper.turnOff()
    let (warm, end) = (try #require(first), footprint())
    let share = (processorTime() - before) / length * 100
    print("after \(warm.seconds) s \(warm.megabytes) MB, at the end \(end) MB, \(share)% of a core")
    #expect(end - warm.megabytes < Self.mostGrowth)
    #expect(looks > 0 && !settings.isVisible)
  }
}
