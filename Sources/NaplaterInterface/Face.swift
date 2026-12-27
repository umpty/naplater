package import AppKit

/// The face of the mark in the menu bar: eyes wide open while the Mac is kept awake, shut while it may sleep.
package enum Face: Sendable, CaseIterable {
  case awake
  case asleep

  private static let size = CGSize(width: 20, height: 16)
  /// Distance of an eye to the middle, and of the eyes to the top.
  private static let eye = CGPoint(x: 5, y: 5)
  private static let pupil: CGFloat = 3
  private static let lid = CGSize(width: 6, height: 2)
  private static let mouth = CGRect(x: 3, y: 11, width: 14, height: 3)

  package var image: NSImage {
    let image = NSImage(size: Self.size, flipped: true) { area in
      NSColor.black.setFill()
      for side in [-1.0, 1] {
        let middle = CGPoint(x: area.midX + side * Self.eye.x, y: Self.eye.y)
        eye(at: middle).fill()
      }
      NSBezierPath(
        roundedRect: Self.mouth, xRadius: Self.mouth.height / 2, yRadius: Self.mouth.height / 2
      ).fill()
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = self == .awake ? "Awake" : "Off"
    return image
  }

  private func eye(at middle: CGPoint) -> NSBezierPath {
    let size =
      self == .awake ? CGSize(width: 2 * Self.pupil, height: 2 * Self.pupil) : Self.lid
    let area = CGRect(
      x: middle.x - size.width / 2, y: middle.y - size.height / 2, width: size.width,
      height: size.height)
    return NSBezierPath(
      roundedRect: area, xRadius: size.height / 2, yRadius: size.height / 2)
  }
}
