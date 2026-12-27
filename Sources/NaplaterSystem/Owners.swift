import AppKit
package import NaplaterCore

package enum Owners {
  private static let longestPath = 4096

  /// The application that a process belongs to, also when it is one of its helpers.
  package static func owner(of process: Int32) -> Owner? {
    var bytes = [UInt8](repeating: 0, count: longestPath)
    let length = unsafe proc_pidpath(process, &bytes, UInt32(bytes.count))
    guard length > 0 else { return nil }
    return owner(at: String(decoding: bytes.prefix(Int(length)), as: UTF8.self))
  }

  package static func owner(at path: String) -> Owner {
    let parts = path.split(separator: "/")
    guard let application = parts.firstIndex(where: { $0.hasSuffix(".app") }),
      application + 1 < parts.count
    else { return Owner(name: parts.last.map(String.init) ?? "", bundle: nil) }
    let bundle = "/" + parts[...application].joined(separator: "/")
    let info = Bundle(path: bundle)
    let name =
      info?.localizedInfoDictionary?["CFBundleDisplayName"] as? String
      ?? info?.localizedInfoDictionary?["CFBundleName"] as? String
      ?? String(parts[application].dropLast(4))
    return Owner(name: name, bundle: bundle)
  }
}
