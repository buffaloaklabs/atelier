import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Plans and files no one should rely on: numbers that are not finite or out of range, entity expansion, deep
/// nesting, a FIFO, a symbolic link, an oversized file (decisions 365 and 366). Every one is refused or reported as a
/// problem, and none crashes or blocks. Made-up files only.
struct HostileInputTests {
    private let importer = MagicPlanImporter(capturedAt: Date(timeIntervalSince1970: 1_790_000_000))

    /// A one-room plan with a door and a window, with `replace` applied to the text.
    private func plan(_ replace: (String) -> String = { $0 }) -> String {
        let text = """
            <plan mpVersion="1" interiorWallWidth="0.12" exteriorWallWidth="0.25"><floor floorType="0" uid="f">
            <symbolInstance id="floor" uid="s"><values><value key="ceilingHeight">2.5</value></values></symbolInstance>
            <symbolInstance id="W-1-1" uid="a.b"><values><value key="wallItemHeight">2.03</value>\
            <value key="wallItemDistanceToFloor">0</value></values></symbolInstance>
            <floorRoom uid="r" x="1" y="1" rotation="0" type="Bedroom">
            <point interior_x="0" interior_y="0"/><point interior_x="4" interior_y="0"/>
            <point interior_x="4" interior_y="3"/><point interior_x="0" interior_y="3"/>
            <values><value key="ceilingHeight">2.5</value></values>
            <door symbolId="doorhinged" symbolInstance="W-1-1" point="0" u="0.5" width="0.8" orientation="2"/>
            <window symbolId="windowhung" point="2" u="0.5" width="1.0"/>
            </floorRoom></floor></plan>
            """
        return replace(text)
    }

    private func run(_ xml: String) throws -> MagicPlanImport {
        try importer.importPlan(planXML: Data(xml.utf8))
    }

    @Test func aWallIndexOutOfRangeIsAProblemNotACrash() throws {
        for value in ["1e19", "-1", "2.5", "9999999999999999999999", "x"] {
            let result = try run(plan { $0.replacingOccurrences(of: #"point="0""#, with: "point=\"\(value)\"") })
            let found = try #require(result.rooms.first)
            #expect(!found.issues.isEmpty, "\(value)")
            #expect(found.extracted.room.openings.count == 1, "\(value)")  // the window, not the door
        }
    }

    @Test func notANumberAndInfinityAreProblems() throws {
        for value in ["nan", "inf", "-inf"] {
            let height = try #require(
                try run(
                    plan {
                        $0.replacingOccurrences(
                            of: "<value key=\"wallItemHeight\">2.03", with: "<value key=\"wallItemHeight\">\(value)")
                    }
                ).rooms.first)
            #expect(height.issues.contains { $0.problem.contains("left out") }, "\(value)")
            let width = try #require(
                try run(plan { $0.replacingOccurrences(of: #"width="0.8""#, with: "width=\"\(value)\"") }).rooms.first)
            #expect(!width.issues.isEmpty, "\(value)")
            let vertex = try #require(
                try run(
                    plan {
                        $0.replacingOccurrences(
                            of: #"interior_x="4" interior_y="0""#, with: "interior_x=\"\(value)\" interior_y=\"0\"")
                    }
                ).rooms.first)
            #expect(!vertex.issues.isEmpty, "\(value)")
        }
        let wide = try run(
            plan { $0.replacingOccurrences(of: #"interiorWallWidth="0.12""#, with: #"interiorWallWidth="inf""#) })
        #expect(wide.log.warnings.contains { $0.message.contains("interiorWallWidth") })
    }

    @Test func aNegativeSillOrAWideOpeningAboveTheCeilingIsAProblem() throws {
        let negative = try #require(
            try run(
                plan {
                    $0.replacingOccurrences(of: "wallItemDistanceToFloor\">0", with: "wallItemDistanceToFloor\">-0.5")
                }
            ).rooms.first)
        #expect(negative.issues.contains { $0.problem.contains("left out") })
        let high = try #require(
            try run(
                plan {
                    $0.replacingOccurrences(of: "wallItemHeight\">2.03", with: "wallItemHeight\">0")
                        .replacingOccurrences(of: "wallItemDistanceToFloor\">0", with: "wallItemDistanceToFloor\">2.6")
                }
            ).rooms.first)
        #expect(high.issues.contains { $0.problem.contains("runs to the ceiling") })
        #expect(
            !FoundRoom(
                name: "x", floor: nil, proposals: .none, ceilingSource: nil, unconfirmed: [], issues: high.issues,
                room: high.extracted.room, log: high.extracted.log, status: .pending
            ).canAdd)
    }

    /// Every numeric field of the plan, with every hostile value: no crash, and the plan imports or is refused.
    @Test func fuzzingTheNumericFields() {
        let fields = [
            #"x="1""#, #"y="1""#, #"interior_x="4""#, #"interior_y="3""#, #"point="2""#, #"u="0.5""#,
            #"width="1.0""#, #"orientation="2""#, #"rotation="0""#, #"floorType="0""#, "2.03</value>", "2.5</value>",
            #"exteriorWallWidth="0.25""#,
        ]
        let values = ["nan", "inf", "-inf", "1e19", "-1e19", "1e308", "-5", "", "abc", "0x10", "1e-320"]
        for field in fields {
            for value in values {
                let replaced: String
                if field.hasSuffix("</value>") {
                    replaced = "\(value)</value>"
                } else {
                    let key = field.prefix { $0 != "=" }
                    replaced = "\(key)=\"\(value)\""
                }
                let xml = plan { $0.replacingOccurrences(of: field, with: replaced) }
                do {
                    let result = try run(xml)
                    for found in result.rooms where found.issues.isEmpty {
                        #expect((try? found.extracted.room.validated()) != nil, "\(field) \(value)")
                    }
                } catch {
                    // A refusal is fine; a crash would not get here.
                }
            }
        }
    }

    @Test func entityExpansionAndDeepNestingAreRefused() {
        let lol = """
            <?xml version="1.0"?><!DOCTYPE plan [<!ENTITY a "aaaaaaaaaa"><!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;">\
            <!ENTITY c "&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;"><!ENTITY d "&c;&c;&c;&c;&c;&c;&c;&c;&c;&c;">\
            <!ENTITY e "&d;&d;&d;&d;&d;&d;&d;&d;&d;&d;"><!ENTITY f "&e;&e;&e;&e;&e;&e;&e;&e;&e;&e;">\
            <!ENTITY g "&f;&f;&f;&f;&f;&f;&f;&f;&f;&f;"><!ENTITY h "&g;&g;&g;&g;&g;&g;&g;&g;&g;&g;">]>\
            <plan><floor floorType="0" uid="f"><floorRoom uid="r" x="0" y="0" type="Hall"><label>&h;</label>\
            </floorRoom></floor></plan>
            """
        let started = Date()
        let expanded = try? run(lol)
        #expect(expanded == nil || expanded?.rooms.first?.extracted.room.name.count ?? 0 < 1_000_000)
        let deep =
            "<plan><floor floorType=\"0\" uid=\"f\">" + String(repeating: "<a>", count: 100_000)
            + String(repeating: "</a>", count: 100_000) + "</floor></plan>"
        _ = try? run(deep)
        #expect(Date().timeIntervalSince(started) < 30)
    }

    @Test func aFIFOIsRefusedWithoutBlocking() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(mkfifo(folder.appending(path: "plan.xml").path, 0o644) == 0)
        #expect(throws: MagicPlanImportError.self) { try importer.importPlan(at: folder) }
        #expect(throws: RoomImportError.self) { try RoomImport.read(folder) }
    }

    @Test func aFolderNamedLikeTheFileIsRefused() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(
            at: folder.appending(path: "plan.xml"), withIntermediateDirectories: true)
        #expect(throws: MagicPlanImportError.self) { try importer.importPlan(at: folder) }
    }

    @Test func anOversizedFileIsRefused() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "plan.xml")
        FileManager.default.createFile(atPath: file.path, contents: Data("<plan>".utf8))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(SourceFile.maximumBytes + 1))
        try handle.close()
        #expect {
            try importer.importPlan(at: folder)
        } throws: { error in
            (error as? MagicPlanImportError)?.description.contains("more than the 32 MB") == true
        }
    }

    @Test func aSymbolicLinkIsReadThroughAndCopiedAsAFile() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let real = directory.appending(path: "real")
        try SyntheticMagicPlanExport.row(of: [try fixtureCatalog.room("living-rect").validated()]).write(to: real)
        let linked = directory.appending(path: "linked")
        try FileManager.default.createDirectory(at: linked, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: linked.appending(path: "plan.xml"), withDestinationURL: real.appending(path: "plan.xml"))
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        let record = try ImportLibrary(house: house).create(from: linked)
        let copy = house.url.appending(path: "imports/\(record.id)/plan.xml")
        let kind = try FileManager.default.attributesOfItem(atPath: copy.path)[.type] as? FileAttributeType
        #expect(kind == .typeRegular)
        #expect(try Data(contentsOf: copy) == Data(contentsOf: real.appending(path: "plan.xml")))
    }

    @Test func anUnreadableCeilingIsAProblemTheCeilingEditorFixes() throws {
        for value in ["nan", "inf", "-2.4", "tall"] {
            let found = try #require(
                try run(
                    plan {
                        $0.replacingOccurrences(
                            of: "ceilingHeight\">2.5</value></values>\n<door",
                            with: "ceilingHeight\">\(value)</value></values>\n<door")
                    }
                ).rooms.first)
            #expect(found.issues.contains { $0.path == "/ceilingHeight" }, "\(value)")
        }
        let floorBad = try #require(
            try run(
                plan {
                    $0.replacingOccurrences(
                        of: "<value key=\"ceilingHeight\">2.5</value></values></symbolInstance>",
                        with: "<value key=\"ceilingHeight\">nan</value></values></symbolInstance>"
                    )
                    .replacingOccurrences(
                        of: "<values><value key=\"ceilingHeight\">2.5</value></values>\n<door", with: "<door")
                }
            ).rooms.first)
        #expect(floorBad.issues.contains { $0.path == "/ceilingHeight" && $0.problem.contains("floor's") })
    }
}
