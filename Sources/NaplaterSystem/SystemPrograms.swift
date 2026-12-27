package import AppKit
package import NaplaterCore
package import NaplaterInterface
import UniformTypeIdentifiers

@MainActor
package final class SystemPrograms: Programs {
  package init() {}

  package var open: [ProgramInfo] {
    NSWorkspace.shared.runningApplications
      .filter { $0.activationPolicy == .regular && !$0.isTerminated }
      .compactMap { program in
        guard let id = program.bundleIdentifier, let name = program.localizedName else {
          return nil
        }
        return ProgramInfo(
          process: program.processIdentifier, choice: ProgramChoice(id: id, name: name),
          icon: program.icon)
      }
      .sorted {
        $0.choice.name.localizedStandardCompare($1.choice.name) == .orderedAscending
      }
  }

  package func owner(of process: Int32) -> Owner? { Owners.owner(of: process) }

  package func icon(at path: String) -> NSImage? { NSWorkspace.shared.icon(forFile: path) }

  package func icon(of identifier: String) -> NSImage? {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier).flatMap {
      icon(at: $0.path(percentEncoded: false))
    }
  }

  package func show(_ path: String) {
    NSWorkspace.shared.openApplication(at: URL(filePath: path), configuration: .init())
  }

  package func choose() async -> ProgramChoice? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.application]
    panel.directoryURL = .applicationDirectory
    guard await panel.begin() == .OK, let file = panel.url, let bundle = Bundle(url: file),
      let id = bundle.bundleIdentifier
    else { return nil }
    let name = Owners.owner(at: file.appending(path: "Contents").path(percentEncoded: false)).name
    return ProgramChoice(id: id, name: name)
  }
}
