// swift-tools-version: 6.2
import PackageDescription

/// HONOME's local packages, kept out of the app so that `swift test` runs them on the Mac without
/// a simulator (docs/tech/ios.md "プロジェクトの形"). macOS is listed only for that.
///
/// - HONOMEDesign: the design tokens of packages/design, written by apps/ios/Scripts/gen-ios.ts
///   into Sources/HONOMEDesign/Generated, the fonts the app bundles (Generated/Fonts, with their
///   license), and the small code that applies them.
/// - HONOMEDomain: the rules (決まりの処理). packages/domain is their source of truth.
/// - HONOMESharedCaseTests run the shared cases of every package (packages/*/cases), the same
///   files the TypeScript side runs, against HONOMEDomain and HONOMEDesign.
/// - HONOMEShell: the frame of the app around its screens: the tabs, the state a window keeps,
///   how a window starts, and the ways it may turn.
/// - HONOMEInternal: what only the development build uses: the launch route (`-route`). The app
///   of every day does not call it (the app reads it behind INTERNAL).
/// - HONOMEDiagnostics: what the app keeps on the phone about itself: the builds opened on it and
///   the reports MetricKit delivers (docs/tech/ios.md "落ちたときの報告"). Apart from the
///   shell, as it has nothing to do with the screens and only touches files.
let package = Package(
  name: "HONOMEKit",
  platforms: [.iOS("27.0"), .macOS("15.0")],
  products: [
    .library(name: "HONOMERegion", targets: ["HONOMERegion"]),
    .library(name: "HONOMEStore", targets: ["HONOMEStore"]),
    .library(name: "HONOMEAPI", targets: ["HONOMEAPI"]),
    .library(name: "HONOMEAccount", targets: ["HONOMEAccount"]),
    .library(name: "HONOMEDesign", targets: ["HONOMEDesign"]),
    .library(name: "HONOMEDomain", targets: ["HONOMEDomain"]),
    .library(name: "HONOMEShell", targets: ["HONOMEShell"]),
    .library(name: "HONOMEDiagnostics", targets: ["HONOMEDiagnostics"]),
    .library(name: "HONOMECamera", targets: ["HONOMECamera"]),
    .library(name: "HONOMELocation", targets: ["HONOMELocation"]),
    .library(name: "HONOMEInternal", targets: ["HONOMEInternal"]),
  ],
  dependencies: [
    .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1")
  ],
  targets: [
    .target(name: "HONOMEAPI"),
    .target(name: "HONOMECamera"),
    .testTarget(name: "HONOMECameraTests", dependencies: ["HONOMECamera"]),
    .target(name: "HONOMELocation"),
    .testTarget(name: "HONOMELocationTests", dependencies: ["HONOMELocation"]),
    .target(
      name: "HONOMEStore",
      dependencies: [
        "HONOMEAPI", "HONOMEDomain", "HONOMELocation",
        .product(name: "GRDB", package: "GRDB.swift"),
      ],
      resources: [.copy("Migrations")]),
    .target(
      name: "HONOMEAccount",
      dependencies: ["HONOMEAPI", "HONOMEDomain", "HONOMEStore", "HONOMEDiagnostics"]),
    .testTarget(name: "HONOMEAPITests", dependencies: ["HONOMEAPI"]),
    .testTarget(
      name: "HONOMEStoreTests",
      dependencies: [
        "HONOMEStore", "HONOMEAPI", "HONOMEDomain", "HONOMELocation",
        .product(name: "GRDB", package: "GRDB.swift"),
      ]),
    .testTarget(
      name: "HONOMEAccountTests",
      dependencies: [
        "HONOMEAccount", "HONOMEStore", "HONOMEAPI", "HONOMEDomain", "HONOMEDiagnostics",
        .product(name: "GRDB", package: "GRDB.swift"),
      ], resources: [.copy("Fixtures")]),
    .target(name: "HONOMEDesign", resources: [.copy("Generated/Fonts")]),
    .target(name: "HONOMEDomain"),
    .target(name: "HONOMEShell"),
    .target(name: "HONOMEDiagnostics"),
    .target(name: "HONOMERegion"),
    .testTarget(
      name: "HONOMERegionTests", dependencies: ["HONOMERegion"], resources: [.copy("Fixtures")]),
    .target(name: "HONOMEInternal", dependencies: ["HONOMEShell"]),
    .testTarget(name: "HONOMEDesignTests", dependencies: ["HONOMEDesign"]),
    .testTarget(
      name: "HONOMESharedCaseTests", dependencies: ["HONOMEDomain", "HONOMEDesign", "HONOMEAPI"]),
    .testTarget(name: "HONOMEShellTests", dependencies: ["HONOMEShell"]),
    .testTarget(name: "HONOMEDiagnosticsTests", dependencies: ["HONOMEDiagnostics"]),
    .testTarget(name: "HONOMEInternalTests", dependencies: ["HONOMEInternal", "HONOMEShell"]),
  ],
  swiftLanguageModes: [.v6]
)
