import Foundation
import Testing

/// The anchored viewer's guards (decision 523): no test reaches the network, ARKit or a headset; Network is imported
/// only in `DrawingRoomLink/Live/`, Security in the link only by its Keychain store, ARKit only by the visionOS app,
/// RealityKit only by Object Capture, the visionOS app and the iPhone app; and the link and the vision kit import only their modules.
/// Every forbidden string is built from pieces, so the guards do not catch themselves, and this file is left out of
/// the scans. The rules for folders that do not exist yet pass until they do.
struct AnchoredViewerGuardTests {
    private static let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private static let thisFile = URL(fileURLWithPath: #filePath).lastPathComponent

    /// Every Swift file under `folder`, by its path from the repo's root, skipping build products, generated projects
    /// and the throwaway `Spikes/`.
    static func swiftFiles(under folder: String) -> [(path: String, text: String)] {
        let root = repoRoot.appending(path: folder)
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        var files: [(String, String)] = []
        let skipped: Set<String> = [".build", "build", ".git", ".swiftpm", "Spikes"]
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey])
        while let url = enumerator?.nextObject() as? URL {
            if skipped.contains(url.lastPathComponent) || url.pathExtension == "xcodeproj" {
                enumerator?.skipDescendants()
                continue
            }
            guard url.pathExtension == "swift", let text = try? String(contentsOf: url, encoding: .utf8) else {
                continue
            }
            let relative = String(url.standardizedFileURL.path.dropFirst(repoRoot.standardizedFileURL.path.count + 1))
            files.append((relative, text))
        }
        return files
    }

    /// Every test file but this one.
    static func testFiles() -> [(path: String, text: String)] {
        swiftFiles(under: "Tests").filter { !$0.path.hasSuffix("/" + thisFile) }
    }

    /// Every source file of the package and the apps.
    static func sourceFiles() -> [(path: String, text: String)] {
        swiftFiles(under: "Sources") + swiftFiles(under: "Apps")
    }

    /// The modules a file imports, from its `import` lines (`@testable` and attributes dropped).
    static func imports(of text: String) -> Set<String> {
        var modules: Set<String> = []
        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ").filter { !$0.hasPrefix("@") }
            guard words.count >= 2, words[0] == "import" else { continue }
            let name = words.last.map(String.init) ?? ""
            modules.insert(String(name.split(separator: ".").first ?? ""))
        }
        return modules
    }

    static func found(in files: [(path: String, text: String)], _ forbidden: [String]) -> [String] {
        files.flatMap { file in forbidden.filter { file.text.contains($0) }.map { "\(file.path): \($0)" } }
    }

    @Test func noTestReachesTheNetwork() {
        let forbidden = [
            "NW" + "Listener", "NW" + "Browser", "NW" + "Connection", "Network" + "Listener", "Network" + "Browser",
            "Network" + "Connection", "NetworkLink" + "Transport", "NetworkLink" + "Browser",
            "NetworkLink" + "Listener", "import " + "Network", "KeychainLink" + "KeyStore", "LiveAnchored" + "Viewer",
        ]
        let found = Self.found(in: Self.testFiles(), forbidden)
        #expect(found.isEmpty, "\(found)")
    }

    @Test func noTestReachesARKitOrAHeadset() {
        let forbidden = [
            "ARKit" + "Session", "WorldTracking" + "Provider", "PlaneDetection" + "Provider",
            "SceneReconstruction" + "Provider", "HandTracking" + "Provider", "Hand" + "Anchor",
            "ObjectTracking" + "Provider", "Reference" + "Object(", "import " + "ARKit",
        ]
        let found = Self.found(in: Self.testFiles(), forbidden)
        #expect(found.isEmpty, "\(found)")
    }

    /// No test names the headset's drawing: the system's occlusion, an occluding material, the room's tracking, the
    /// reconstructed mesh, a texture, the app's paint (decision 844), or the placement mode's ghosts, guidance and hand
    /// tracking (decision 1299). They run on the device alone.
    @Test func noTestNamesTheHeadsetsDrawing() {
        let forbidden = [
            "EnvironmentBlending" + "Component", "Occlusion" + "Material", "RoomTracking" + "Provider",
            "SceneReconstruction" + "Provider(", "Texture" + "Resource", "Paint" + "Entities",
            "GroundingShadow" + "Component", "Ghost" + "Entities", "Guidance" + "Entities", "Piece" + "Tracking",
            "Change" + "Entities",
        ]
        let found = Self.found(in: Self.testFiles(), forbidden)
        #expect(found.isEmpty, "\(found)")
    }

    /// No test opens the microphone or reads speech, and the headset's app alone does (decision 2115).
    @Test func noTestListensAndOnlyTheVisionAppDoes() {
        let forbidden = [
            "import " + "Speech", "Speech" + "Reader", "Speech" + "Analyzer", "Speech" + "Transcriber",
            "Dictation" + "Transcriber", "AVAudio" + "Engine", "AVAudio" + "Session",
        ]
        let found = Self.found(in: Self.testFiles(), forbidden)
        #expect(found.isEmpty, "\(found)")
        let outside = Self.sourceFiles().filter {
            Self.imports(of: $0.text).contains("Speech")
                && $0.path != "Apps/AtelierVision/Sources/SpeechReader.swift"
        }
        #expect(outside.isEmpty, "\(outside.map(\.path))")
    }

    @Test func networkIsImportedOnlyInTheLinksLiveFolder() {
        let outside = Self.sourceFiles().filter {
            Self.imports(of: $0.text).contains("Network") && !$0.path.hasPrefix("Sources/DrawingRoomLink/Live/")
        }
        #expect(outside.isEmpty, "\(outside.map(\.path))")
        let security = Self.swiftFiles(under: "Sources/DrawingRoomLink").filter {
            Self.imports(of: $0.text).contains("Security")
                && $0.path != "Sources/DrawingRoomLink/Live/KeychainLinkKeyStore.swift"
        }
        #expect(security.isEmpty, "\(security.map(\.path))")
    }

    @Test func arkitIsImportedOnlyByTheVisionApp() {
        let outside = Self.sourceFiles().filter {
            Self.imports(of: $0.text).contains("ARKit") && !$0.path.hasPrefix("Apps/AtelierVision/Sources/")
        }
        #expect(outside.isEmpty, "\(outside.map(\.path))")
    }

    @Test func realityKitStaysOutOfCoreStudioAndLink() {
        let outside = Self.sourceFiles().filter {
            Self.imports(of: $0.text).contains("RealityKit")
                && !$0.path.hasPrefix("Sources/AtelierObject" + "Capture/")
                && !$0.path.hasPrefix("Apps/AtelierVision/Sources/")
                && !$0.path.hasPrefix("Apps/AtelierPhone/Sources/")
        }
        #expect(outside.isEmpty, "\(outside.map(\.path))")
    }

    @Test func coreAndTheVisionKitImportOnlyTheirModules() {
        let visionKit: Set<String> = ["Foundation", "simd", "Observation", "AtelierCore", "DrawingRoomLink"]
        let link: Set<String> = ["Foundation", "CryptoKit", "Synchronization", "AtelierCore"]
        var found: [String] = []
        for file in Self.swiftFiles(under: "Sources/AtelierVisionKit") {
            found += Self.imports(of: file.text).subtracting(visionKit).map { "\(file.path): \($0)" }
        }
        for file in Self.swiftFiles(under: "Sources/DrawingRoomLink")
        where !file.path.hasPrefix("Sources/DrawingRoomLink/Live/") {
            found += Self.imports(of: file.text).subtracting(link).map { "\(file.path): \($0)" }
        }
        #expect(found.isEmpty, "\(found)")
    }
}
