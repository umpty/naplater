// swift-tools-version: 6.4

import PackageDescription

let settings: [SwiftSetting] = [
  .treatAllWarnings(as: .error),
  .strictMemorySafety(),
  .enableUpcomingFeature("ExistentialAny"),
  .enableUpcomingFeature("ImmutableWeakCaptures"),
  .enableUpcomingFeature("InferIsolatedConformances"),
  .enableUpcomingFeature("InternalImportsByDefault"),
  .enableUpcomingFeature("MemberImportVisibility"),
  .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
  name: "naplater",
  platforms: [.macOS(.v15)],
  products: [
    .executable(
      name: "naplater",
      targets: ["NaplaterApp"]
    )
  ],
  targets: [
    .target(
      name: "NaplaterCore",
      swiftSettings: settings
    ),
    .target(
      name: "NaplaterInterface",
      dependencies: ["NaplaterCore"],
      swiftSettings: settings
    ),
    .target(
      name: "NaplaterSystem",
      dependencies: ["NaplaterCore", "NaplaterInterface"],
      swiftSettings: settings
    ),
    .executableTarget(
      name: "NaplaterApp",
      dependencies: ["NaplaterCore", "NaplaterInterface", "NaplaterSystem"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "NaplaterTests",
      dependencies: ["NaplaterCore", "NaplaterInterface"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "NaplaterSystemTests",
      dependencies: ["NaplaterCore", "NaplaterInterface", "NaplaterSystem", "NaplaterApp"],
      swiftSettings: settings
    ),
  ],
  swiftLanguageModes: [.v6]
)
