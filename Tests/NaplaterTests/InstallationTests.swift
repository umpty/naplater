import NaplaterCore
import Testing

struct InstallationTests {
  private func image(_ places: String..., isWriteable: Bool = false) -> MountedImage {
    MountedImage(isWriteable: isWriteable, places: places)
  }

  @Test func ejectsOnlyItsOwnImages() {
    let images = [
      image("/Volumes/naplater"), image("/Volumes/Naplater 2"), image("/Volumes/naplater 13"),
      image("/Volumes/naplater backup"), image("/Volumes/other"), image("/Volumes/my naplater"),
      image("/Volumes/naplater/x"), image("/private/tmp/naplater"), image(),
      image("/Volumes/naplater", isWriteable: true),
    ]
    #expect(
      Installation(bundle: "/Applications/naplater.app", images: images)
        == .eject(["/Volumes/naplater", "/Volumes/Naplater 2", "/Volumes/naplater 13"]))
    #expect(Installation(bundle: "/Applications/naplater.app", images: []) == .eject([]))
  }

  @Test func offersToMoveOnlyFromItsOwnImage() {
    let images = [image("/Volumes/naplater 1")]
    #expect(Installation(bundle: "/Volumes/naplater 1/naplater.app", images: images) == .move)
    #expect(
      Installation(bundle: "/Volumes/naplater 11/naplater.app", images: images)
        == .eject(["/Volumes/naplater 1"]))
    let shuffled = "/private/var/folders/a/b/d/AppTranslocation/C/d/naplater.app"
    #expect(Installation(bundle: shuffled, images: images) == .move)
    #expect(Installation(bundle: shuffled, images: []) == .eject([]))
  }
}
