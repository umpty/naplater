import AppKit
package import Foundation
package import NaplaterCore

/// The disk images that are mounted. Asks macOS and reads nothing on them, which could need a permission.
package enum DiskImages {
  private static let mostAttempts = 5
  private static let attemptInterval = Duration.seconds(2)

  package static func mounted() async -> [MountedImage] {
    let answer = try? await Launch.output(
      URL(filePath: "/usr/bin/hdiutil"), ["info", "-plist"])
    return answer.map(images(in:)) ?? []
  }

  package static func images(in answer: Data) -> [MountedImage] {
    // SAFETY: nobody asks for the format, so there is nothing to write it to.
    let list = try? unsafe PropertyListSerialization.propertyList(from: answer, format: nil)
    let images = (list as? [String: Any])?["images"] as? [[String: Any]] ?? []
    return images.map { image in
      let parts = image["system-entities"] as? [[String: Any]] ?? []
      return MountedImage(
        isWriteable: image["writeable"] as? Bool ?? true,
        places: parts.compactMap { $0["mount-point"] as? String })
    }
  }

  /// Leaves an image alone that something still uses. A copy of the application that was opened from it needs a moment
  /// to end.
  @concurrent package static func eject(_ places: [String]) async {
    var rest = places
    for _ in 0..<mostAttempts {
      rest = rest.filter { place in
        (try? NSWorkspace.shared.unmountAndEjectDevice(at: URL(filePath: place))) == nil
      }
      if rest.isEmpty { return }
      try? await Task.sleep(for: attemptInterval)
    }
  }

  /// Copies the application to its folder, in the place of the one that is there. The old one goes to the bin.
  @concurrent package static func install(_ bundle: URL, in folder: URL) async throws -> URL {
    let files = FileManager.default
    let place = folder.appending(path: "naplater.app")
    let copy = folder.appending(path: ".naplater-\(UUID().uuidString).app")
    do {
      try files.copyItem(at: bundle, to: copy)
      if files.fileExists(atPath: place.path(percentEncoded: false)) {
        // SAFETY: nobody asks where it went, as above.
        try unsafe files.trashItem(at: place, resultingItemURL: nil)
      }
      try files.moveItem(at: copy, to: place)
    } catch {
      try? files.removeItem(at: copy)
      throw error
    }
    return place
  }
}
