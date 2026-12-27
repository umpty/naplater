import AppKit

/// Every size and colour that is not one of the system. Nothing else holds a number that is seen.
enum Theme {
  enum Space {
    static let tiny: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let wide: CGFloat = 24
  }

  enum Size {
    static let small: CGFloat = 16
    static let control: CGFloat = 24
    static let mark: CGFloat = 64
    static let row: CGFloat = 40
    static let rowWithNote: CGFloat = 52
    static let fieldWidth: CGFloat = 144
    static let settingsWidth: CGFloat = 480
    static let untilWidth: CGFloat = 288
  }

  enum Radius {
    static let card: CGFloat = 12
  }

  enum Text {
    static let body: CGFloat = 13
    static let note: CGFloat = 11
  }

  @MainActor
  enum Color {
    /// The ground of rows that belong together.
    static let plate = NSColor(name: nil) {
      NSColor(white: $0.isDark ? 1 : 0, alpha: $0.isDark ? 0.06 : 0.04)
    }
    /// The ground of a day that is not chosen.
    static let well = NSColor(name: nil) {
      NSColor(white: $0.isDark ? 1 : 0, alpha: $0.isDark ? 0.14 : 0.1)
    }
    /// The accent of the user as the ground of a letter, and the letter on it. Some accents are too light for white.
    static let chosen = NSColor(name: nil) { _ in accent.ground }
    static let onChosen = NSColor(name: nil) { _ in accent.text }

    private static let enoughContrast: CGFloat = 4.5
    private static let step: CGFloat = 0.04
    private static let most: CGFloat = 0.3

    private static var accent: (ground: NSColor, text: NSColor) {
      let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
      for share in stride(from: 0, through: most, by: step) {
        let ground = accent.blended(withFraction: share, of: .black) ?? accent
        if ground.contrast(to: .white) >= enoughContrast { return (ground, .white) }
      }
      return (accent, .black)
    }
    /// The red of the system is too light for small words.
    static let problem = NSColor(name: nil) {
      $0.isDark
        ? NSColor(srgbRed: 1, green: 0.5, blue: 0.47, alpha: 1)
        : NSColor(srgbRed: 0.76, green: 0.12, blue: 0.1, alpha: 1)
    }
  }
}

extension NSAppearance {
  var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension NSColor {
  /// How bright the eye finds an opaque colour, from 0 to 1.
  private var luminance: CGFloat {
    guard let color = usingColorSpace(.sRGB) else { return 0 }
    func linear(_ value: CGFloat) -> CGFloat {
      value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
      + 0.0722 * linear(color.blueComponent)
  }

  func contrast(to other: NSColor) -> CGFloat {
    let (first, second) = (luminance, other.luminance)
    return (max(first, second) + 0.05) / (min(first, second) + 0.05)
  }
}
