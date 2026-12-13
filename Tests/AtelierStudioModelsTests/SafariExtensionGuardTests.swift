import Foundation
import Testing

/// Send to Drawing Room's guards (decision 505): no test reaches the live app group container or launches Safari or the
/// extension; the group is named only in its places; the extension asks for the active tab alone, makes no network
/// call and reads no stored data; and it reads the hidden view's own script. Every forbidden string is built from
/// pieces, so the guards do not catch themselves, and this file is left out of the scans.
struct SafariExtensionGuardTests {
    private static let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    private static let thisFile = URL(fileURLWithPath: #filePath).lastPathComponent
    private static let group = "2T9N6267MP.com" + ".buffaloak"
    private static let extensionFolder = repoRoot.appending(path: "Apps/AtelierMac/SendToDrawingRoom")
    private static let extensionResources = extensionFolder.appending(path: "Resources")

    /// Every Swift file under `Tests/` but this one, with its text.
    static func testFiles() throws -> [(name: String, text: String)] {
        try swiftFiles(under: repoRoot.appending(path: "Tests")).filter { $0.name != thisFile }
    }

    /// Every file under `folder` with one of `extensions`, skipping build products and generated projects.
    static func files(under folder: URL, extensions: Set<String>) throws -> [(name: String, text: String)] {
        var files: [(String, String)] = []
        let skipped: Set<String> = [".build", "build", ".git", ".swiftpm"]
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
        while let url = enumerator?.nextObject() as? URL {
            if skipped.contains(url.lastPathComponent) || url.pathExtension == "xcodeproj" {
                enumerator?.skipDescendants()
                continue
            }
            guard extensions.contains(url.pathExtension),
                let text = try? String(contentsOf: url, encoding: .utf8)
            else { continue }
            let relative = String(url.standardizedFileURL.path.dropFirst(repoRoot.standardizedFileURL.path.count + 1))
            files.append((relative, text))
        }
        return files
    }

    static func swiftFiles(under folder: URL) throws -> [(name: String, text: String)] {
        try files(under: folder, extensions: ["swift"]).map {
            (URL(fileURLWithPath: $0.name).lastPathComponent, $0.text)
        }
    }

    /// No test reaches the live app group container (decision 505).
    @Test func noTestNamesTheLiveAppGroup() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles() {
            for forbidden in [
                Self.group, "forSecurityApplication" + "GroupIdentifier", "LiveListing" + "Inbox",
                "Group " + "Containers",
            ] where text.contains(forbidden) {
                found.append("\(name): \(forbidden)")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// No test launches Safari or the extension (decision 505).
    @Test func noTestLaunchesSafari() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles() {
            for forbidden in [
                "com.apple" + ".Safari", "SFSafari" + "Application", "SFSafariExtension" + "Manager", "plugin" + "kit",
                "-a Saf" + "ari", "SafariWebExtension" + "Handler",
            ] where text.contains(forbidden) {
                found.append("\(name): \(forbidden)")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// The group is named the same everywhere, and only in its places: `LiveListingInbox.swift`, the extension's
    /// handler, the two entitlements files and `project.yml`.
    @Test func theAppGroupIsNamedOnlyInItsPlaces() throws {
        let named =
            try Self.files(under: Self.repoRoot.appending(path: "Sources"), extensions: ["swift", "js", "json"])
            + Self.files(
                under: Self.repoRoot.appending(path: "Apps/AtelierMac"),
                extensions: ["swift", "entitlements", "yml", "js", "json", "plist"])
        let places = named.filter { $0.text.contains(Self.group) }
        #expect(
            Set(places.map(\.name)) == [
                "Sources/AtelierStudioModels/LiveListingInbox.swift",
                "Apps/AtelierMac/SendToDrawingRoom/SafariWebExtension" + "Handler.swift",
                "Apps/AtelierMac/SendToDrawingRoom/SendToDrawingRoom.entitlements",
                "Apps/AtelierMac/Sources/AtelierMac.entitlements",
                "Apps/AtelierMac/project.yml",
            ])
        let full = Self.group + ".Atelier"
        for (name, text) in places {
            // Every mention is the full identifier, and none is followed by more of a name.
            let mentions = text.components(separatedBy: Self.group).count - 1
            let fullMentions = text.components(separatedBy: full).count - 1
            #expect(mentions == fullMentions, "\(name)")
            for after in text.components(separatedBy: full).dropFirst() {
                #expect(after.first.map { !$0.isLetter && !$0.isNumber && $0 != "." } ?? true, "\(name)")
            }
        }
    }

    /// The extension asks for the active tab only, makes no network call and reads no stored data or cookies (the
    /// spec's anti-goals).
    @Test func theExtensionAsksForTheActiveTabOnly() throws {
        let manifestData = try Data(contentsOf: Self.extensionResources.appending(path: "manifest.json"))
        let manifest = try #require(try JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        #expect(manifest["manifest_version"] as? Int == 3)
        #expect(Set(manifest["permissions"] as? [String] ?? []) == ["activeTab", "scripting", "nativeMessaging"])
        for key in [
            "host_permissions", "optional_permissions", "optional_host_permissions", "content_scripts", "background",
            "externally_connectable", "web_accessible_resources",
        ] {
            #expect(manifest[key] == nil, "\(key)")
        }
        for file in ["popup.js", "popup.html", "popup.css"] {
            let text = try String(contentsOf: Self.extensionResources.appending(path: file), encoding: .utf8)
            for forbidden in [
                "fetch" + "(", "XMLHttp" + "Request", "Web" + "Socket", "send" + "Beacon", "cook" + "ies",
                "stor" + "age",
                "http" + "://", "https" + "://", "Event" + "Source",
            ] {
                #expect(!text.contains(forbidden), "\(file): \(forbidden)")
            }
        }
        let handler = try String(
            contentsOf: Self.extensionFolder.appending(path: "SafariWebExtension" + "Handler.swift"), encoding: .utf8)
        for forbidden in ["URL" + "Session", "URL" + "Request", "NW" + "Connection", "Network"] {
            #expect(!handler.contains(forbidden), "handler: \(forbidden)")
        }
    }

    /// One reading script: `project.yml` references `Sources/AtelierListing/ExtractProductPage.js`, and no copy exists.
    @Test func theExtensionReadsTheSameScript() throws {
        let project = try String(
            contentsOf: Self.repoRoot.appending(path: "Apps/AtelierMac/project.yml"), encoding: .utf8)
        #expect(project.contains("- path: ../../Sources/AtelierListing/ExtractProductPage.js"))
        var copies: [String] = []
        let skipped: Set<String> = [".build", "build", ".git", ".swiftpm"]
        let enumerator = FileManager.default.enumerator(at: Self.repoRoot, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            if skipped.contains(url.lastPathComponent) || url.pathExtension == "xcodeproj" {
                enumerator?.skipDescendants()
                continue
            }
            if url.lastPathComponent == "ExtractProductPage.js" { copies.append(url.path) }
        }
        #expect(copies.count == 1, "\(copies)")
        #expect(copies.first?.hasSuffix("Sources/AtelierListing/ExtractProductPage.js") == true)
        // The popup injects that file, at most twice (the second in the page's world for a Cylindo viewer's live
        // features; decision 858), and the extension carries no script of its own but the popup (decision 505).
        let popup = try String(contentsOf: Self.extensionResources.appending(path: "popup.js"), encoding: .utf8)
        #expect(popup.components(separatedBy: "executeScript(").count == 3)
        #expect(popup.components(separatedBy: "files: [\"ExtractProductPage.js\"]").count == 3)
        #expect(popup.components(separatedBy: "files: [").count == 3)
        let scripts = try FileManager.default.contentsOfDirectory(atPath: Self.extensionResources.path)
            .filter { $0.lowercased().hasSuffix(".js") || $0.lowercased().hasSuffix(".mjs") }
        #expect(scripts == ["popup.js"])
    }
}
