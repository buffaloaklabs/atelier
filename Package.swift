// swift-tools-version: 6.4

import PackageDescription

/// `AtelierCore` and `AtelierStudio` are optimized in a debug build too: unoptimized, their geometry and image code took
/// most of the tests' time (decision 1450). Only the optimizer differs from a plain debug build: `DEBUG` stays defined,
/// and assertions, preconditions and overflow checks stay on. `ATELIER_UNOPTIMIZED=1` leaves them unoptimized, to step
/// through their code in a debugger.
let optimizedInDebug: [SwiftSetting] =
    Context.environment["ATELIER_UNOPTIMIZED"] == "1"
    ? [] : [.unsafeFlags(["-O", "-assert-config", "Debug"], .when(configuration: .debug))]

let package = Package(
    name: "Atelier",
    platforms: [
        .macOS(.v27),
        .visionOS(.v27),
        .iOS(.v27),
    ],
    products: [
        .library(name: "AtelierCore", targets: ["AtelierCore"]),
        .library(name: "AtelierDesigner", targets: ["AtelierDesigner"]),
        .library(name: "AtelierDevModels", targets: ["AtelierDevModels"]),
        .library(name: "AtelierEvals", targets: ["AtelierEvals"]),
        .library(name: "AtelierUSD", targets: ["AtelierUSD"]),
        .library(name: "AtelierCLIKit", targets: ["AtelierCLIKit"]),
        .library(name: "AtelierStudio", targets: ["AtelierStudio"]),
        .library(name: "AtelierStudioUI", targets: ["AtelierStudioUI"]),
        .library(name: "AtelierStudioModels", targets: ["AtelierStudioModels"]),
        .library(name: "AtelierObjectCapture", targets: ["AtelierObjectCapture"]),
        .library(name: "AtelierListing", targets: ["AtelierListing"]),
        .library(name: "AtelierPluginHost", targets: ["AtelierPluginHost"]),
        .library(name: "DrawingRoomLink", targets: ["DrawingRoomLink"]),
        .library(name: "AtelierVisionKit", targets: ["AtelierVisionKit"]),
        .library(name: "AtelierPhoneKit", targets: ["AtelierPhoneKit"]),
        .executable(name: "atelier", targets: ["atelier"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.8.2"),
        .package(url: "https://github.com/anthropics/ClaudeForFoundationModels.git", exact: "0.2.3"),
        .package(url: "https://github.com/jpsim/Yams", exact: "6.2.2"),
    ],
    targets: [
        // Yams is imported only in `Playbook/FrontMatter.swift`, to read YAML front matter.
        .target(
            name: "AtelierCore", dependencies: [.product(name: "Yams", package: "Yams")],
            swiftSettings: optimizedInDebug),
        .target(name: "AtelierDesigner", dependencies: ["AtelierCore"]),
        .target(name: "AtelierDesignerTestSupport", dependencies: ["AtelierDesigner"]),
        // `MockCatalogPlugin`: a made-up catalog plugin and its stand-in network, shared by the plugin tests of
        // `AtelierStudioTests` and `AtelierCLIKitTests` (decision 935).
        .target(name: "AtelierPluginTestSupport", dependencies: ["AtelierCore", "AtelierStudio"]),
        // What the tests of several targets share and no product links: a wait with a limit, and Swift files read as text
        // by the guard tests (decision 2053).
        .target(name: "AtelierTestSupport", swiftSettings: optimizedInDebug),
        .target(name: "AtelierEvals", dependencies: ["AtelierCore", "AtelierDesigner"]),
        // The only target that imports USDKit: a room and a layout as a USDZ file for Quick Look; and a piece's models
        // converted and simplified (decisions 437 and 438),
        // and a Draco-compressed GLB rewritten as a plain one (decision 516).
        .target(name: "AtelierUSD", dependencies: ["AtelierCore", "CMeshOptimizer", "CDraco"]),
        // meshoptimizer v1.3, vendored unmodified with its MIT license (decision 436): `VERSION` names the commit.
        .target(name: "CMeshOptimizer", exclude: ["LICENSE.md", "VERSION"]),
        // Draco 1.5.9's decoder, vendored unmodified with its Apache 2.0 license (decision 516): `VERSION` names the
        // commit and the files; `generated/` holds the configuration header Draco's CMake writes, and `shim/` and
        // `include/` Drawing Room's own C interface.
        .target(
            name: "CDraco",
            exclude: ["LICENSE", "AUTHORS", "VERSION"],
            cxxSettings: [.headerSearchPath("src"), .headerSearchPath("generated")]
        ),
        // macOS only: SwiftPM cannot limit a target's platforms, so its sources sit inside `#if os(macOS)`.
        .target(
            name: "AtelierDevModels",
            dependencies: [
                "AtelierDesigner",
                .product(
                    name: "ClaudeForFoundationModels", package: "ClaudeForFoundationModels",
                    condition: .when(platforms: [.macOS])),
            ]
        ),
        .target(
            name: "AtelierCLIKit",
            dependencies: [
                "AtelierCore", "AtelierDesigner", "AtelierEvals", "AtelierUSD",
                // `PieceCatalog`'s checked reading for `export usdz --pieces` (decision 312).
                "AtelierStudio",
                // The CLI-backed models and the registry; macOS only.
                .target(name: "AtelierDevModels", condition: .when(platforms: [.macOS])),
                // `atelier pieces capture`'s Object Capture; macOS only (decision 424).
                .target(name: "AtelierObjectCapture", condition: .when(platforms: [.macOS])),
                // `atelier listing`'s page loader and, later, its preparer and generator; macOS only (decision 433).
                .target(name: "AtelierListing", condition: .when(platforms: [.macOS])),
                // `atelier plugins`' sandboxed program host; macOS only (decision 965).
                .target(name: "AtelierPluginHost", condition: .when(platforms: [.macOS])),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .executableTarget(name: "atelier", dependencies: ["AtelierCLIKit"]),
        // macOS only, its sources inside `#if os(macOS)`: the one target that imports RealityKit, for Object Capture's
        // `PhotogrammetrySession` behind `AtelierStudio`'s `CaptureProcessing` (decision 424). No test names it.
        .target(name: "AtelierObjectCapture", dependencies: ["AtelierStudio"]),
        // macOS only, its sources inside `#if os(macOS)`: every live part of adding a piece from a product page, behind
        // `AtelierStudio`'s protocols: the offscreen WebKit loader, the network, the model preparer, Tripo, 1Password
        // and the ledger's spending (decision 433). Unit tests use the stand-ins; `ListingGuardTests` keeps them there.
        .target(
            name: "AtelierListing",
            dependencies: [
                "AtelierStudio", "AtelierUSD", "AtelierEvals", "AtelierDesigner",
                .target(name: "AtelierDevModels", condition: .when(platforms: [.macOS])),
            ],
            resources: [.copy("ExtractProductPage.js")]
        ),
        // macOS only, its sources inside `#if os(macOS)`: the only target that starts a plugin's program, in a
        // `sandbox-exec` profile under limits, behind `AtelierStudio`'s `PluginProgramHosting` (decision 965). Imports
        // Foundation, Darwin and `AtelierStudio`; no test starts a live program except the owner's gated one
        // (`PluginHostGuardTests`).
        .target(name: "AtelierPluginHost", dependencies: ["AtelierStudio"]),
        // Foundation and AtelierCore only: what the studio does that can be tested without SwiftUI.
        .target(name: "AtelierStudio", dependencies: ["AtelierCore"], swiftSettings: optimizedInDebug),
        // The anchored viewer's link between the Mac and the headset (decision 523): messages, framing, pairing, the
        // model cache and both ends of a session. Foundation, CryptoKit, Synchronization and AtelierCore only, except
        // `Live/`, the one folder that imports Network (and Security, for the Keychain); no test names a live type
        // (`AnchoredViewerGuardTests`).
        .target(name: "DrawingRoomLink", dependencies: ["AtelierCore"]),
        // The headset app's logic, over Core and the link: a scene's placement, the saved scene and anchors, the
        // alignment session and `HeadsetModel` (decision 528). Foundation, simd and Observation only besides; ARKit and
        // RealityKit stay in `Apps/AtelierVision` (`AnchoredViewerGuardTests`).
        .target(name: "AtelierVisionKit", dependencies: ["AtelierCore", "DrawingRoomLink"]),
        // macOS only: the studio's SwiftUI views and model, over AtelierStudio; its sources sit inside `#if os(macOS)`.
        // `AtelierUSD` for `PieceModelCheck`, a piece's model measured against its size.
        .target(name: "AtelierStudioUI", dependencies: ["AtelierStudio", "AtelierUSD"]),
        // The iPhone and iPad app's logic and its plan view (decision 1467): the house found in iCloud and read, never
        // written. `AtelierStudioUI` for the plan's painter and colors, the only files of it not macOS only; RealityKit
        // and touches stay in `Apps/AtelierPhone`.
        .target(
            name: "AtelierPhoneKit", dependencies: ["AtelierCore", "AtelierStudio", "AtelierUSD", "AtelierStudioUI"]),
        // macOS only, its sources inside `#if os(macOS)`: what connects the studio to the models and the ledger. The
        // views see only `AtelierStudio`'s protocols, so `AtelierStudioUI` links no model (decision 310).
        .target(
            name: "AtelierStudioModels",
            dependencies: [
                "AtelierStudio", "AtelierDesigner", "AtelierEvals",
                // `StudioServices`, which `StudioAppSupport` fills for the app; the views still link no model.
                "AtelierStudioUI",
                .target(name: "AtelierDevModels", condition: .when(platforms: [.macOS])),
                // The live `CaptureProcessing` the app is handed (decision 424).
                .target(name: "AtelierObjectCapture", condition: .when(platforms: [.macOS])),
                // Add from Product Page's live services (decision 448).
                .target(name: "AtelierListing", condition: .when(platforms: [.macOS])),
                // The anchored viewer over the link (decision 526).
                .target(name: "DrawingRoomLink", condition: .when(platforms: [.macOS])),
            ]
        ),
        .testTarget(name: "AtelierCoreTests", dependencies: ["AtelierCore"]),
        .testTarget(name: "AtelierTestSupportTests", dependencies: ["AtelierTestSupport"]),
        .testTarget(
            name: "AtelierUSDTests",
            dependencies: ["AtelierUSD", "AtelierCore", "AtelierTestSupport", "CMeshOptimizer", "CDraco"],
            resources: [.copy("Resources")]),
        .testTarget(
            name: "AtelierStudioTests",
            dependencies: ["AtelierStudio", "AtelierPluginTestSupport", "AtelierTestSupport"]),
        .testTarget(
            name: "AtelierPluginHostTests", dependencies: ["AtelierPluginHost", "AtelierStudio", "AtelierTestSupport"]),
        .testTarget(
            name: "DrawingRoomLinkTests", dependencies: ["DrawingRoomLink", "AtelierCore", "AtelierTestSupport"]),
        .testTarget(
            name: "AtelierVisionKitTests", dependencies: ["AtelierVisionKit", "DrawingRoomLink", "AtelierCore"]),
        .testTarget(
            name: "AtelierPhoneKitTests", dependencies: ["AtelierPhoneKit", "AtelierStudio", "AtelierUSD", "AtelierCore"]),
        .testTarget(
            name: "AtelierListingTests",
            dependencies: ["AtelierListing", "AtelierStudio", "AtelierUSD", "AtelierEvals"],
            resources: [.copy("Resources")]
        ),
        // Also makes `swift test` compile every view, so `just check` catches a broken app without `xcodebuild`.
        .testTarget(
            name: "AtelierStudioUITests",
            dependencies: ["AtelierStudioUI", "AtelierStudio", "AtelierPluginTestSupport", "AtelierTestSupport"]),
        .testTarget(
            name: "AtelierStudioModelsTests",
            dependencies: [
                "AtelierStudioModels", "AtelierDesignerTestSupport", "AtelierEvals", "AtelierTestSupport",
                // The stand-in `claude` behind `ClaudeCodeLanguageModel`; macOS only.
                .target(name: "AtelierDevModels", condition: .when(platforms: [.macOS])),
                // `AnchoredViewer`'s tests over the memory network.
                .target(name: "DrawingRoomLink", condition: .when(platforms: [.macOS])),
            ]
        ),
        .testTarget(
            name: "AtelierCLIKitTests",
            dependencies: [
                "AtelierCLIKit", "AtelierDesignerTestSupport", "AtelierPluginTestSupport", "AtelierUSD",
                "AtelierTestSupport",
                // For `eval run` against stand-in CLIs; macOS only.
                .target(name: "AtelierDevModels", condition: .when(platforms: [.macOS])),
            ]
        ),
        .testTarget(
            name: "AtelierDesignerTests",
            dependencies: ["AtelierDesigner", "AtelierDesignerTestSupport"],
            exclude: ["Golden"]
        ),
        .testTarget(
            name: "AtelierEvalsTests",
            dependencies: [
                "AtelierEvals", "AtelierDesignerTestSupport",
                // For the end-to-end test of a CLI-backed model whose binary is missing; macOS only.
                .target(name: "AtelierDevModels", condition: .when(platforms: [.macOS])),
            ],
            exclude: ["Degenerate"]
        ),
        .testTarget(
            name: "AtelierDevModelsTests",
            dependencies: [
                "AtelierDevModels", "AtelierTestSupport",
                .product(
                    name: "ClaudeForFoundationModels", package: "ClaudeForFoundationModels",
                    condition: .when(platforms: [.macOS])),
            ],
            resources: [.copy("Recorded")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
