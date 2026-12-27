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
    .library(
      name: "Naplater",
      targets: ["Naplater"]
    ),
    .executable(
      name: "naplater",
      targets: ["NaplaterCLI"]
    ),
  ],
  dependencies: [
    .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
    .package(url: "https://github.com/apple/swift-system", from: "1.9.1"),
  ],
  targets: [
    .target(
      name: "Naplater",
      swiftSettings: settings
    ),
    .executableTarget(
      name: "NaplaterCLI",
      dependencies: [
        "Naplater",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
        .product(name: "SystemPackage", package: "swift-system"),
      ],
      swiftSettings: settings
    ),
    .testTarget(
      name: "NaplaterTests",
      dependencies: ["Naplater"],
      swiftSettings: settings
    ),
    .testTarget(
      name: "NaplaterCLITests",
      dependencies: ["NaplaterCLI"],
      swiftSettings: settings
    ),
  ],
  swiftLanguageModes: [.v6]
)
