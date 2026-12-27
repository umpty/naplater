import Foundation

/// A disk image that is mounted.
package struct MountedImage: Sendable, Equatable {
  package let isWriteable: Bool
  package let places: [String]

  package init(isWriteable: Bool, places: [String]) {
    self.isWriteable = isWriteable
    self.places = places
  }

  /// macOS adds a number when there is a volume of the same name.
  fileprivate var isOurs: Bool {
    !isWriteable
      && places.contains { $0.lowercased().wholeMatch(of: /\/volumes\/naplater( \d+)?/) != nil }
  }
}

/// What is left to do after somebody opened the application.
package enum Installation: Sendable, Equatable {
  /// It runs from a disk image, and is gone with it.
  case move
  /// It is installed, and these images are only in the way.
  case eject([String])

  /// Where macOS shows a program that came from the internet, and does not say where it lies.
  private static let shuffled = "/AppTranslocation/"

  package init(bundle: String, images: [MountedImage]) {
    let places = images.filter(\.isOurs).flatMap(\.places)
    let isOnImage = places.contains { bundle.hasPrefix($0 + "/") }
    self =
      isOnImage || bundle.contains(Self.shuffled) && !places.isEmpty ? .move : .eject(places)
  }
}
