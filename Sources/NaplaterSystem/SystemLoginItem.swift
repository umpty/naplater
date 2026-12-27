package import NaplaterInterface
import ServiceManagement

@MainActor
package final class SystemLoginItem: LoginItem {
  package init() {}

  package var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

  package var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

  package func openSettings() { SMAppService.openSystemSettingsLoginItems() }

  package func setEnabled(_ enabled: Bool) throws {
    if enabled {
      try SMAppService.mainApp.register()
    } else {
      try SMAppService.mainApp.unregister()
    }
  }
}
