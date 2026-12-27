import AppKit
package import NaplaterCore
package import SwiftUI

package enum SettingsPage: String, CaseIterable, Sendable {
  case general = "General"
  case triggers = "Triggers"

  package var symbol: String {
    switch self {
    case .general: "gearshape"
    case .triggers: "calendar.badge.clock"
    }
  }
}

package struct SettingsView: View {
  private let page: SettingsPage
  @State private var model: SettingsModel

  package init(page: SettingsPage, model: SettingsModel) {
    self.page = page
    self.model = model
  }

  package var body: some View {
    VStack(spacing: Theme.Space.wide) {
      switch page {
      case .general: general
      case .triggers: triggers
      }
    }
    .padding(Theme.Space.large)
    .frame(width: Theme.Size.settingsWidth)
    .fixedSize(horizontal: false, vertical: true)
  }

  @ViewBuilder private var general: some View {
    SettingsSection {
      SettingsRow("Open at login", problem: model.loginProblem) {
        HStack(spacing: Theme.Space.medium) {
          if model.loginProblem != nil { Button("Login Items") { model.openLoginItems() } }
          switchControl(
            "Open at login", Binding(get: { model.opensAtLogin }, set: model.setOpensAtLogin))
        }
      }
      SettingsRow("Shortcut", problem: model.shortcutProblem) {
        ShortcutField(model: model)
          .frame(width: Theme.Size.fieldWidth, height: Theme.Size.control)
      }
    }
    SettingsSection {
      menu("Turn On lasts", model.binding(\.onMinutes), onChoices) {
        Words.length($0 == 0 ? .endless : .seconds($0 * 60))
      }
      SettingsRow("Countdown in menu bar") {
        switchControl("Countdown in menu bar", model.binding(\.showsCountdown))
      }
    }
    if model.hasBattery {
      SettingsSection {
        menu("Battery limit", model.binding(\.batteryLimit), batteryLimits) {
          $0 == 0 ? "Off" : "\($0)%"
        }
      }
    }
  }

  @ViewBuilder private var triggers: some View {
    SettingsSection("Schedule") {
      ForEach(model.preferences.triggers.schedules) { ScheduleRow(schedule: $0, model: model) }
      SettingsRow("") {
        Button("Add Schedule") { model.addSchedule() }
      }
    }
    if model.hasBattery {
      SettingsSection("Power") {
        SettingsRow("On power adapter") {
          switchControl("On power adapter", model.binding(\.triggers.onAdapter))
        }
        SettingsRow("On battery") {
          switchControl("On battery", model.binding(\.triggers.onBattery))
        }
      }
    }
    SettingsSection("While Running") {
      ForEach(model.preferences.triggers.programs) { ProgramRow(program: $0, model: model) }
      SettingsRow("") {
        Menu("Add Application") {
          ForEach(addable) { program in Button(program.name.shown) { model.add(program) } }
          Divider()
          Button("Other…") { Task { await model.addOther() } }
        }
        .fixedSize()
      }
    }
  }

  private var addable: [ProgramChoice] {
    model.programs.open.map(\.choice).filter {
      !model.preferences.triggers.programs.map(\.id).contains($0.id)
    }
  }

  private var onChoices: [Int] {
    Set(Preferences.onChoices + [model.preferences.onMinutes]).subtracting([0]).sorted() + [0]
  }

  private var batteryLimits: [Int] {
    Set(Preferences.batteryLimits + [model.preferences.batteryLimit]).sorted()
  }

  private func switchControl(_ label: String, _ isOn: Binding<Bool>) -> some View {
    Toggle(label, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
  }

  private func menu(
    _ label: String, _ selection: Binding<Int>, _ choices: [Int], _ name: @escaping (Int) -> String
  ) -> some View {
    SettingsRow(label) {
      Picker(label, selection: selection) {
        ForEach(choices, id: \.self) { Text(name($0)).tag($0) }
      }
      .labelsHidden().pickerStyle(.menu).filling()
      .frame(width: Theme.Size.fieldWidth, alignment: .trailing)
    }
  }
}

extension View {
  /// Menus as wide as the room they get. Before macOS 26 they are that by themselves.
  @ViewBuilder fileprivate func filling() -> some View {
    if #available(macOS 26, *) { buttonSizing(.flexible) } else { self }
  }
}

/// The days and hours of one schedule. It ends the next day when it ends before it starts.
private struct ScheduleRow: View {
  let schedule: Schedule
  let model: SettingsModel

  /// In the order of the week where the user lives.
  private var days: [Int] {
    let first = Calendar.autoupdatingCurrent.firstWeekday
    return (0..<7).map { (first - 1 + $0) % 7 + 1 }
  }

  var body: some View {
    HStack(spacing: Theme.Space.small) {
      HStack(spacing: Theme.Space.tiny) {
        ForEach(days, id: \.self) { day in
          DayButton(day: day, isOn: schedule.days.contains(day)) {
            model.change(schedule) { $0.days.formSymmetricDifference([day]) }
          }
        }
      }
      Spacer(minLength: 0)
      TimeField(label: "Start", minutes: schedule.start) { start in
        model.change(schedule) { $0.start = start }
      }
      Text("–").foregroundStyle(.secondary).accessibilityHidden(true)
      TimeField(label: "End", minutes: schedule.end) { end in
        model.change(schedule) { $0.end = end }
      }
      RemoveButton(label: "Remove Schedule") { model.remove(schedule) }
    }
    .padding(.horizontal, Theme.Space.medium)
    .frame(height: Theme.Size.row)
  }
}

private struct DayButton: View {
  let day: Int
  let isOn: Bool
  let change: () -> Void

  var body: some View {
    let calendar = Calendar.autoupdatingCurrent
    Button(action: change) {
      Text(calendar.veryShortStandaloneWeekdaySymbols[day - 1])
        .font(.system(size: Theme.Text.note, weight: .medium))
        .foregroundStyle(isOn ? Color(nsColor: Theme.Color.onChosen) : .primary)
        .frame(width: Theme.Size.control, height: Theme.Size.control)
        .background(Color(nsColor: isOn ? Theme.Color.chosen : Theme.Color.well), in: .circle)
        .contentShape(.circle)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(calendar.standaloneWeekdaySymbols[day - 1])
    .accessibilityAddTraits(isOn ? .isSelected : [])
  }
}

/// An hour and a minute that belong to no day, so that no change of the clock can touch them.
private struct TimeField: View {
  let label: String
  let minutes: Int
  let change: (Int) -> Void
  private static let minute: TimeInterval = 60

  var body: some View {
    DatePicker(
      label,
      selection: Binding {
        Date(timeIntervalSinceReferenceDate: TimeInterval(minutes) * Self.minute)
      } set: { date in
        let minutes = Int((date.timeIntervalSinceReferenceDate / Self.minute).rounded(.down))
        let day = Schedule.minutesPerDay
        change((minutes % day + day) % day)
      }, displayedComponents: .hourAndMinute
    )
    .labelsHidden().datePickerStyle(.field).environment(\.timeZone, .gmt).fixedSize()
  }
}

private struct ProgramRow: View {
  let program: ProgramChoice
  let model: SettingsModel

  var body: some View {
    HStack(spacing: Theme.Space.small) {
      if let icon = model.programs.icon(of: program.id) {
        Image(nsImage: icon).resizable()
          .frame(width: Theme.Size.control, height: Theme.Size.control)
          .accessibilityHidden(true)
      }
      Text(program.name.shown).font(.system(size: Theme.Text.body)).lineLimit(1)
      Spacer(minLength: 0)
      RemoveButton(label: "Remove \(program.name.shown)") { model.remove(program) }
    }
    .padding(.horizontal, Theme.Space.medium)
    .frame(height: Theme.Size.row)
  }
}

private struct RemoveButton: View {
  let label: String
  let remove: () -> Void

  var body: some View {
    Button(action: remove) {
      Image(systemName: "minus.circle").font(.system(size: Theme.Text.body))
        .foregroundStyle(.secondary)
        .frame(width: Theme.Size.control, height: Theme.Size.control, alignment: .trailing)
        .contentShape(.rect)
    }
    .buttonStyle(.plain).accessibilityLabel(label).help(label)
  }
}

/// Rows that belong together on one plate, with a line between them.
private struct SettingsSection<Rows: View>: View {
  private let title: String?
  private let rows: Rows

  init(_ title: String? = nil, @ViewBuilder rows: () -> Rows) {
    self.title = title
    self.rows = rows()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Space.small) {
      if let title {
        Text(title).font(.system(size: Theme.Text.body, weight: .semibold))
          .padding(.leading, Theme.Space.medium).accessibilityAddTraits(.isHeader)
      }
      VStack(spacing: 0) {
        Group(subviews: rows) { rows in
          ForEach(rows) { row in
            row
            if row.id != rows.last?.id { Divider().padding(.horizontal, Theme.Space.medium) }
          }
        }
      }
      .background(Color(nsColor: Theme.Color.plate), in: .rect(cornerRadius: Theme.Radius.card))
    }
  }
}

/// A name at the left and a control at the right, always of one height unless something is wrong.
private struct SettingsRow<Control: View>: View {
  private let title: String
  private let problem: String?
  private let control: Control

  init(_ title: String, problem: String? = nil, @ViewBuilder control: () -> Control) {
    self.title = title
    self.problem = problem
    self.control = control()
  }

  var body: some View {
    HStack(spacing: Theme.Space.medium) {
      VStack(alignment: .leading, spacing: 2) {
        if !title.isEmpty { Text(title).font(.system(size: Theme.Text.body)) }
        if let problem {
          Text(problem).font(.system(size: Theme.Text.note))
            .foregroundStyle(Color(nsColor: Theme.Color.problem)).lineLimit(1)
        }
      }
      Spacer(minLength: 0)
      control
    }
    .padding(.horizontal, Theme.Space.medium)
    .frame(height: problem == nil ? Theme.Size.row : Theme.Size.rowWithNote)
  }
}

/// The settings in a window with one tab per page.
@MainActor
package final class SettingsWindow {
  package let window: NSWindow
  private let tabs = NSTabViewController()

  package init(model: SettingsModel) {
    tabs.tabStyle = .toolbar
    for page in SettingsPage.allCases {
      let content = NSHostingController(rootView: SettingsView(page: page, model: model))
      content.sizingOptions = .preferredContentSize
      content.title = page.rawValue
      let item = NSTabViewItem(viewController: content)
      item.label = page.rawValue
      item.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
      tabs.addTabViewItem(item)
    }
    window = NSWindow(contentViewController: tabs)
    window.styleMask = [.titled, .closable]
    window.isReleasedWhenClosed = false
    window.toolbarStyle = .preference
  }

  package func select(_ page: SettingsPage) {
    tabs.selectedTabViewItemIndex = SettingsPage.allCases.firstIndex(of: page) ?? 0
  }
}
