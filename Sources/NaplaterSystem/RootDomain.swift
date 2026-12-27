import Foundation
import IOKit
import IOKit.pwr_mgt

/// The part of the kernel that decides about sleep.
enum RootDomain {
  static var service: io_service_t {
    // SAFETY: the name ends with a zero, and the description of the service is used up by the call.
    unsafe IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
  }

  static func property(_ name: String) -> Any? {
    let service = service
    guard service != IO_OBJECT_NULL else { return nil }
    defer { IOObjectRelease(service) }
    // SAFETY: the call hands over one reference to the value, which is taken here.
    return unsafe IORegistryEntryCreateCFProperty(service, name as CFString, nil, 0)?
      .takeRetainedValue()
  }

  /// Nothing for a Mac without a lid.
  static var isLidClosed: Bool? { property(kAppleClamshellStateKey) as? Bool }

  /// Opens the way to the kernel for one call.
  static func call(_ use: (io_connect_t) -> IOReturn) -> IOReturn {
    let service = service
    guard service != IO_OBJECT_NULL else { return kIOReturnNoDevice }
    defer { IOObjectRelease(service) }
    var connection: io_connect_t = IO_OBJECT_NULL
    // SAFETY: the connection is written by the call and closed below.
    let result = unsafe IOServiceOpen(service, mach_task_self_, 0, &connection)
    guard result == kIOReturnSuccess else { return result }
    defer { IOServiceClose(connection) }
    return use(connection)
  }
}
