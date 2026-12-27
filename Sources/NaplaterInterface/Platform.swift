package import AppKit
package import NaplaterCore

@MainActor
package protocol HotKeys: AnyObject {
  /// Called when a combination may have become free, or a key has moved to another place on the keyboard.
  var changed: () -> Void { get set }
  /// Calls `action` when the keys are pressed in any program, until the registration is released.
  /// Fails when the system or another program does not let go of the keys.
  func register(_ shortcut: Shortcut, action: @escaping @MainActor () -> Void)
    -> Result<HotKeyRegistration, ShortcutProblem>
  /// Calls `heard` for the next key that is pressed with `modifiers`, also when another program or the system would get
  /// it. Says why when the combination cannot be had.
  func listen(
    with modifiers: Shortcut.Modifiers,
    heard: @escaping @MainActor (UInt16, ShortcutProblem?) -> Void
  )
    -> HotKeyRegistration
}

/// A hot key that works until it is released.
@MainActor
package final class HotKeyRegistration {
  private var free: (@MainActor () -> Void)?

  package init(release: @escaping @MainActor () -> Void) {
    free = release
  }

  package func release() {
    free?()
    free = nil
  }
}

@MainActor
package protocol LoginItem: AnyObject {
  var isEnabled: Bool { get }
  /// It is registered, and the user has to allow it in System Settings.
  var needsApproval: Bool { get }
  func setEnabled(_ enabled: Bool) throws
  /// Opens the list of macOS, which also takes an application that macOS refuses here.
  func openSettings()
}

/// An application that runs, or lies on the disk.
package struct ProgramInfo {
  /// Nothing when it does not run.
  package let process: Int32?
  package let choice: ProgramChoice
  package let icon: NSImage?

  package init(process: Int32?, choice: ProgramChoice, icon: NSImage?) {
    self.process = process
    self.choice = choice
    self.icon = icon
  }
}

@MainActor
package protocol Programs: AnyObject {
  /// Those with windows, by name.
  var open: [ProgramInfo] { get }
  func owner(of process: Int32) -> Owner?
  /// The picture of the application at this place.
  func icon(at path: String) -> NSImage?
  /// The picture of the application with this identifier.
  func icon(of identifier: String) -> NSImage?
  /// Brings the application at this place to the front.
  func show(_ path: String)
  /// Lets the user point at an application on the disk.
  func choose() async -> ProgramChoice?
}

/// What the application needs from the system around it.
@MainActor
package struct Host {
  package let assertions: any Assertions
  package let clock: any Clock
  package let around: any Surroundings
  package let lidJob: any LidJob
  package let programs: any Programs
  package let hotKeys: any HotKeys
  package let login: any LoginItem
  package let defaults: any PreferencesStorage
  package let character: (UInt16) -> String?
  /// Puts a window on the screen, with the keyboard.
  package var present: (NSWindow) -> Void = { $0.present() }

  package init(
    assertions: any Assertions, clock: any Clock, around: any Surroundings, lidJob: any LidJob,
    programs: any Programs, hotKeys: any HotKeys, login: any LoginItem,
    defaults: any PreferencesStorage, character: @escaping (UInt16) -> String?
  ) {
    self.assertions = assertions
    self.clock = clock
    self.around = around
    self.lidJob = lidJob
    self.programs = programs
    self.hotKeys = hotKeys
    self.login = login
    self.defaults = defaults
    self.character = character
  }
}
