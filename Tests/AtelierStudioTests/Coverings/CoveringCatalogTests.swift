import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Reading and validating owner covering catalogs (decision 886).
struct CoveringCatalogTests {
    static let fixtureFolder = repoRoot.appending(path: "Fixtures/coverings")
    static let fixtureFile = fixtureFolder.appending(path: "made-up.json")

    @Test func readsMadeUpFixtureCatalog() throws {
        let catalog = try CoveringCatalogFile.read(at: Self.fixtureFile)
        #expect(catalog.id == "made-up")
        #expect(catalog.maker == "Example Shades Co.")
        #expect(catalog.maker.localizedCaseInsensitiveContains("example"))
        #expect(catalog.title == "Example Window Coverings")
        #expect(catalog.entries.count == 12)

        // Every fixture maker uses an "example" name and no real brand or fabric names.
        let folderCatalogs = try CoveringCatalogFolder(url: Self.fixtureFolder).catalogs()
        #expect(folderCatalogs == [catalog])
        for item in folderCatalogs {
            #expect(item.maker.localizedCaseInsensitiveContains("example"))
        }

        // Hex color entry.
        let cloud = try #require(catalog.entries.first { $0.id == "hc-cloud-lf" })
        #expect(cloud.type == .honeycomb)
        #expect(cloud.opacity == .lightFiltering)
        #expect(cloud.mounts == [.inside, .outside])
        let expectedHexColor = try #require(LabColor(srgbHex: "#F2EDE4"))
        let cloudColor = try #require(cloud.color)
        #expect(cloudColor.deltaE2000(expectedHexColor) < 1e-9)

        // L*a*b* color entry.
        let oat = try #require(catalog.entries.first { $0.id == "hc-oat-lf" })
        #expect(oat.color == LabColor(l: 86.0, a: 1.0, b: 7.0))
        #expect(oat.minWidth == 0.35)
        #expect(oat.maxWidth == 2.40)
        #expect(oat.maxHeight == 2.50)
    }

    @Test func readsEmptyCatalog() throws {
        let json = """
            {
              "maker": "Example Shades Co.",
              "title": "Empty Catalog",
              "entries": []
            }
            """
        let catalog = try CoveringCatalogFile.read(Data(json.utf8), id: "empty", fileName: "empty.json")
        #expect(catalog.id == "empty")
        #expect(catalog.entries.isEmpty)
    }

    @Test func folderHandlesMissingFolderAndIgnoresHiddenOrNonJSONFiles() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let missing = root.appending(path: "missing-coverings")
        #expect(try CoveringCatalogFolder(url: missing).catalogs().isEmpty)

        let folder = root.appending(path: "coverings")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Self.fixtureFile, to: folder.appending(path: "made-up.json"))
        try Data("{}".utf8).write(to: folder.appending(path: ".hidden.json"))
        try Data("not json".utf8).write(to: folder.appending(path: "notes.txt"))

        let loaded = try CoveringCatalogFolder(url: folder).catalogs()
        #expect(loaded.count == 1)
        #expect(loaded[0].id == "made-up")
    }

    @Test func standardURLHonorsDataDirectoryEnvironment() {
        let url = CoveringCatalogFolder.standardURL(environment: ["ATELIER_DATA_DIR": "/tmp/atelier-test-data"])
        #expect(url.path == "/tmp/atelier-test-data/coverings")
    }

    @Test func scanCollectsValidCatalogsAndNamesProblemsInMalformedOnes() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.copyItem(at: Self.fixtureFile, to: root.appending(path: "a-valid.json"))
        let broken = """
            {
              "maker": "Example Shades Co.",
              "title": "Broken",
              "entries": [
                { "id": "bad-color", "name": "Broken Shade", "type": "roller", "color": "#ZZZZZZ" }
              ]
            }
            """
        try Data(broken.utf8).write(to: root.appending(path: "b-broken.json"))

        let scan = CoveringCatalogFolder(url: root).scan()
        #expect(scan.catalogs.count == 1)
        #expect(scan.catalogs[0].id == "a-valid")
        #expect(scan.problems.count == 1)
        #expect(scan.problems[0].contains("b-broken.json"))
        #expect(scan.problems[0].contains("bad-color"))

        #expect(throws: CoveringCatalogError.self) {
            try CoveringCatalogFolder(url: root).catalogs()
        }
    }

    @Test(arguments: [
        ("bad-json.json", "{ not json", ["bad-json.json"]),
        ("no-maker.json", #"{"title": "No Maker", "entries": []}"#, ["no-maker.json", "maker"]),
        (
            "newer.json",
            #"{"schemaVersion": 99, "maker": "Example", "title": "Newer", "entries": []}"#,
            ["newer.json", "99"]
        ),
        (
            "bad-hex.json",
            catalogJSON(#"{"id":"shade-1","name":"S","type":"roller","color":"123"}"#),
            ["bad-hex.json", "shade-1"]
        ),
        (
            "bad-lab.json",
            catalogJSON(#"{"id":"shade-2","name":"S","type":"roller","color":{"l":120,"a":0,"b":0}}"#),
            ["bad-lab.json", "shade-2"]
        ),
        (
            "bad-type.json",
            catalogJSON(#"{"id":"shade-3","name":"S","type":"venetian"}"#),
            ["bad-type.json", "shade-3", "venetian"]
        ),
        (
            "bad-opacity.json",
            catalogJSON(#"{"id":"shade-4","name":"S","type":"roller","opacity":"opaque"}"#),
            ["bad-opacity.json", "shade-4", "opaque"]
        ),
        (
            "bad-mount.json",
            catalogJSON(#"{"id":"shade-5","name":"S","type":"roller","mounts":["ceiling"]}"#),
            ["bad-mount.json", "shade-5", "ceiling"]
        ),
        (
            "dup-id.json",
            catalogJSON(#"{"id":"dup-1","name":"A","type":"roller"},{"id":"dup-1","name":"B","type":"roller"}"#),
            ["dup-id.json", "dup-1"]
        ),
        (
            "bad-width.json",
            catalogJSON(#"{"id":"shade-6","name":"S","type":"roller","minWidth":2.0,"maxWidth":1.0}"#),
            ["bad-width.json", "shade-6"]
        ),
    ])
    func malformedCatalogErrorNamesFileAndEntry(fileName: String, json: String, expectedTerms: [String]) throws {
        do {
            _ = try CoveringCatalogFile.read(Data(json.utf8), id: "test", fileName: fileName)
            Issue.record("Expected error for \(fileName)")
        } catch {
            let message = error.description
            for term in expectedTerms {
                #expect(message.contains(term), "Expected '\(term)' in '\(message)'")
            }
        }
    }

    private static func catalogJSON(_ entries: String) -> String {
        #"{"maker":"Example","title":"T","entries":[\#(entries)]}"#
    }

    /// A swatch, its size, its family and how it is made (decision 2131).
    @Test func readsASwatchAndAConstruction() throws {
        func read(_ fields: String) throws -> CoveringCatalogEntry {
            let json = """
                {"maker": "Example Shades Co.", "title": "Example", "entries": [
                  {"id": "a", "name": "Example Linen Sand", "type": "roller", \(fields)}]}
                """
            return try #require(
                try CoveringCatalogFile.read(Data(json.utf8), id: "x", fileName: "x.json").entries.first)
        }
        let entry = try read(
            #""family": "Example Linen", "image": "x/a.jpg", "imageWidth": 0.1, "imageHeight": 0.08, "#
                + #""construction": {"openness": 0.03, "top": "metalFascia"}"#)
        #expect(entry.family == "Example Linen" && entry.image == "x/a.jpg")
        #expect(entry.imageWidth == 0.1 && entry.imageHeight == 0.08)
        #expect(entry.construction == CoveringConstruction(top: .metalFascia, openness: 0.03))
        for bad in [
            #""image": "../a.jpg", "imageWidth": 0.1, "imageHeight": 0.1"#,
            #""image": "/a.jpg", "imageWidth": 0.1, "imageHeight": 0.1"#,
            #""image": "x/a.gif", "imageWidth": 0.1, "imageHeight": 0.1"#,
            #""image": "x/a.jpg""#, #""image": "x/a.jpg", "imageWidth": 0, "imageHeight": 0.1"#,
            #""imageWidth": 0.1, "imageHeight": 0.1"#, #""construction": {"openness": 2}"#, #""construction": {}"#,
        ] {
            #expect(throws: CoveringCatalogError.self, "\(bad)") { try read(bad) }
        }
    }

    @Test func aSwatchIsReadOnlyFromARealFileInTheFolder() throws {
        let folder = CoveringCatalogFolder(url: Self.fixtureFolder)
        let catalog = try CoveringCatalogFile.read(at: Self.fixtureFile)
        let paths = catalog.entries.compactMap(\.image)
        #expect(!paths.isEmpty)
        for path in paths { #expect(folder.imageURL(for: path) != nil, "\(path)") }
        for path in ["", "made-up", "made-up/none.png", "../coverings/made-up.json", "/etc/hosts"] {
            #expect(folder.imageURL(for: path) == nil, "\(path)")
        }
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: base.appending(path: "linked"), withDestinationURL: Self.fixtureFolder.appending(path: "made-up"))
        #expect(CoveringCatalogFolder(url: base).imageURL(for: "linked/wb-oak-rd.png") == nil)
    }
}
