import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// MagicPlan's "Floor Type" read into a found room's floor finish (decisions 1385 and 1386). Every plan here is made up.
struct MagicPlanFloorTypeTests {
    private static let key = "qcustomfield.aaaa1111q1"

    private static let options = """
        <option value="Hardwood"><name language="en">Hardwood</name></option>\
        <option value="Tile"><name language="en">Tile</name></option>\
        <option value="made-up-7"><name language="en">Made-up Cork</name></option>\
        <option value="Slate"/>
        """

    private static func field(
        _ name: String? = "Floor Type", id: String = key, type: String = "list", options: String = options
    ) -> String {
        let title = name.map { "<name language=\"en\">\($0)</name>" } ?? ""
        return "<field id=\"\(id)\" type=\"\(type)\">\(title)\(options)</field>"
    }

    private static func form(_ content: String, symbols: [String] = ["room"]) -> String {
        "<form id=\"made-up\">" + symbols.map { "<symbol id=\"\($0)\"/>" }.joined() + content + "</form>"
    }

    private static func values(_ value: String, key: String = key) -> String {
        "<values><value key=\"\(key)\">\(value)</value></values>"
    }

    /// A one-room plan: `forms` in `EmbeddedSymbols`, before the floors unless `formsLast`, and `inRoom` in the room.
    private static func plan(
        forms: String = form(field()), inRoom: String = "", floor: String = "", formsLast: Bool = false
    ) -> String {
        let embedded = "<EmbeddedSymbols>\(forms)</EmbeddedSymbols>"
        return """
            <plan mpVersion="1" interiorWallWidth="0.12" exteriorWallWidth="0.25">\(formsLast ? "" : embedded)\
            <floor floorType="0" uid="f">\(floor)<floorRoom uid="r" x="0" y="0" rotation="0" type="Bedroom">\
            <point interior_x="0" interior_y="0"/><point interior_x="4" interior_y="0"/>\
            <point interior_x="4" interior_y="3"/><point interior_x="0" interior_y="3"/>\(inRoom)\
            <door symbolId="doorhinged" point="0" u="0.5" width="0.8"/>\
            </floorRoom></floor>\(formsLast ? embedded : "")</plan>
            """
    }

    private static func found(_ xml: String) throws -> MagicPlanImport.Found {
        let importer = MagicPlanImporter(capturedAt: Date(timeIntervalSince1970: 1_790_000_000))
        return try #require(try importer.importPlan(planXML: Data(xml.utf8)).rooms.first)
    }

    private static func floor(_ xml: String) throws -> SurfaceFinish? {
        try found(xml).extracted.room.surfaces?.floor
    }

    private static func finish(_ kind: SurfaceKind, _ word: String, name: String? = nil) -> SurfaceFinish {
        SurfaceFinish(kind: kind, name: name, source: .imported(from: .magicPlan, value: word))
    }

    // MARK: The word

    @Test func aRoomsChoiceIsItsFloor() throws {
        let found = try Self.found(Self.plan(inRoom: Self.values("Tile")))
        #expect(found.extracted.room.surfaces == RoomSurfaces(floor: Self.finish(.tile, "Tile")))
        #expect(found.issues.isEmpty)
        #expect(try Self.floor(Self.plan(inRoom: Self.values("Tile"), formsLast: true)) == Self.finish(.tile, "Tile"))
    }

    /// An option's value can differ from its name; the name is the word. One without a name is its value, and a value
    /// of no option is its own word.
    @Test func theOptionsNameIsTheWord() throws {
        let cork = Self.finish(.other, "Made-up Cork", name: "Made-up Cork")
        #expect(try Self.floor(Self.plan(inRoom: Self.values("made-up-7"))) == cork)
        let slate = Self.finish(.other, "Slate", name: "Slate")
        #expect(try Self.floor(Self.plan(inRoom: Self.values("Slate"))) == slate)
        #expect(try Self.floor(Self.plan(inRoom: Self.values("concrete"))) == Self.finish(.concrete, "concrete"))
        let gone = Self.finish(.other, "Made-up Gone", name: "Made-up Gone")
        #expect(try Self.floor(Self.plan(inRoom: Self.values("Made-up Gone"))) == gone)
    }

    @Test(arguments: ["", "   ", "\n\t ", "&#x200B;", "&#xA0;"])
    func anEmptyValueIsNoFloor(value: String) throws {
        let found = try Self.found(Self.plan(inRoom: Self.values(value)))
        #expect(found.extracted.room.surfaces == nil && found.issues.isEmpty)
    }

    @Test func aLongWordIsCutAndStaysValid() throws {
        let found = try Self.found(Self.plan(inRoom: Self.values(String(repeating: "cork ", count: 2000))))
        let floor = try #require(found.extracted.room.surfaces?.floor)
        #expect(floor.kind == .other)
        #expect((floor.name?.count ?? 0) <= SurfaceFinish.maximumTextLength && (floor.name?.count ?? 0) > 90)
        #expect(floor.source == .imported(from: .magicPlan, value: floor.name ?? ""))
        #expect(found.issues.isEmpty)
    }

    /// One letter can carry any number of combining marks and still be one character, so the word's scalars are cut too,
    /// whether it is the room's own text or an option's name.
    @Test func aWordOfCombiningMarksIsCut() throws {
        let marked = "e" + String(repeating: "\u{301}", count: 20_000)
        let option = "<option value=\"1\"><name language=\"en\">\(marked)</name></option>"
        for xml in [
            Self.plan(inRoom: Self.values(marked)),
            Self.plan(forms: Self.form(Self.field(options: option)), inRoom: Self.values("1")),
        ] {
            let found = try Self.found(xml)
            let name = try #require(found.extracted.room.surfaces?.floor?.name)
            #expect(name.unicodeScalars.count == 4 * SurfaceFinish.maximumTextLength)
            #expect(name.unicodeScalars.first == "e")
            #expect(found.issues.isEmpty)
        }
        // A word of ordinary accents and emoji keeps its 100 characters.
        let family = String(repeating: "e\u{301}", count: 98) + "\u{1F44D}\u{1F3FD}x"
        #expect(try Self.floor(Self.plan(inRoom: Self.values(family)))?.name == family)
    }

    /// Of two options with one value, the first in the file names it.
    @Test func theFirstOfTwoOptionsWithOneValueCounts() throws {
        let options =
            "<option value=\"1\"><name language=\"en\">Tile</name></option>"
            + "<option value=\" 1 \"><name language=\"en\">Carpet</name></option>"
        let xml = Self.plan(forms: Self.form(Self.field(options: options)), inRoom: Self.values("1"))
        #expect(try Self.floor(xml) == Self.finish(.tile, "Tile"))
    }

    @Test func markupAndLineBreaksGoOntoOneLine() throws {
        let value = "  Made-up\n   <b>Cork</b> &amp;&#x2028;Felt &lt;i&gt; "
        let word = "Made-up Cork & Felt <i>"
        #expect(try Self.floor(Self.plan(inRoom: Self.values(value))) == Self.finish(.other, word, name: word))
        #expect(try Self.floor(Self.plan(inRoom: Self.values("\n Hardwood \n"))) == Self.finish(.wood, "Hardwood"))
    }

    @Test(arguments: [
        ("Hardwood", SurfaceKind.wood), ("DECKING", .wood), ("tile", .tile), ("Concrete", .concrete),
        ("Carpet", .carpet), ("Tile floor", .other), ("Vinyl", .other),
    ])
    func eachWordHasAKind(word: String, kind: SurfaceKind) {
        #expect(
            MagicPlanFloorTypes.finish(for: word) == Self.finish(kind, word, name: kind == .other ? word : nil))
    }

    /// The table's words are English, so of a name in two languages the English one is read, wherever it stands.
    @Test func theEnglishNameIsRead() throws {
        let german = "<name language=\"de\">Made-up Bodenbelag</name>"
        let options =
            "<option value=\"1\"><name language=\"de\">Fliesen</name><name language=\"en\">Tile</name></option>"
        let first = Self.field(options: german + options)
        let last = Self.field(options: options).replacingOccurrences(
            of: "<name language=\"en\">Floor Type</name>", with: german + "<name language=\"en\">Floor Type</name>")
        let another = Self.field("Made-up Condition", id: "qcustomfield.aaaa1111q2")
        for field in [first, last] {
            let xml = Self.plan(forms: Self.form(another + field), inRoom: Self.values("1"))
            #expect(try Self.floor(xml) == Self.finish(.tile, "Tile"))
        }
    }

    /// A blank name, English or not and wherever it stands, never takes the place of one with words.
    @Test(arguments: ["", " \n "])
    func aBlankNameIsNoName(blank: String) throws {
        let name = { (language: String, text: String) in "<name language=\"\(language)\">\(text)</name>" }
        let another = Self.field("Made-up Condition", id: "qcustomfield.aaaa1111q2")
        for (first, second) in [("de", "en"), ("en", "de"), ("fr", "de")] {
            for blankFirst in [true, false] where blankFirst || second == "en" {
                let names = { (text: String) in
                    name(first, blankFirst ? blank : text) + name(second, blankFirst ? text : blank)
                }
                let options = "<option value=\"1\">\(names("Tile"))</option>"
                let field = Self.field(nil, options: names("Floor Type") + options)
                let xml = Self.plan(forms: Self.form(another + field), inRoom: Self.values("1"))
                #expect(try Self.floor(xml) == Self.finish(.tile, "Tile"), "\(first) \(second) \(blankFirst)")
            }
        }
    }

    // MARK: Where the value stands

    @Test func aRoomWithoutAChoiceHasNoFinish() throws {
        for inRoom in ["", "<values></values>", "<values><value key=\"ceilingHeight\">2.5</value></values>"] {
            #expect(try Self.found(Self.plan(inRoom: inRoom)).extracted.room.surfaces == nil, "\(inRoom)")
        }
    }

    /// The repeated room, a point, a wall item's and the floor's instance, the plan, a field's default and the building
    /// level are none of them the room's answer.
    @Test func onlyTheRoomsOwnValuesCount() throws {
        let tile = Self.values("Tile")
        let elsewhere =
            "<aggregationLastValidRoom uid=\"r\">\(tile)</aggregationLastValidRoom>"
            + "<point interior_x=\"0\" interior_y=\"3\">\(tile)</point>"
        let instances =
            "<symbolInstance id=\"floor\" uid=\"s\">\(tile)</symbolInstance>"
            + "<symbolInstance id=\"W-1-1\" uid=\"a.b\">\(tile)</symbolInstance>\(tile)"
        let defaulted = Self.form(Self.field(options: Self.options + "<default>Tile</default>" + tile)) + tile
        let xml = Self.plan(forms: defaulted, inRoom: elsewhere, floor: instances)
            .replacingOccurrences(of: "<EmbeddedSymbols>", with: tile + "<EmbeddedSymbols>")
            .replacingOccurrences(of: "floorType=\"0\"", with: "floorType=\"Tile\"")
        #expect(try Self.found(xml).extracted.room.surfaces == nil)
        let own = xml.replacingOccurrences(
            of: "<aggregationLastValidRoom", with: Self.values("Hardwood") + "<aggregationLastValidRoom")
        #expect(try Self.floor(own) == Self.finish(.wood, "Hardwood"))
    }

    @Test func aRepeatedKeyIsReadAsItsLast() throws {
        let twice =
            "<values><value key=\"\(Self.key)\">Tile</value><value key=\"\(Self.key)\">Hardwood</value>"
            + "<value key=\"ceilingHeight\">2.5</value></values>"
        let found = try Self.found(Self.plan(inRoom: twice))
        #expect(found.extracted.room.surfaces?.floor == Self.finish(.wood, "Hardwood"))
        #expect(found.extracted.room.ceilingHeight == 2.5)
    }

    // MARK: The field

    @Test func theRoomsFormIsToldByItsSymbol() throws {
        let inRoom = Self.values("Tile")
        let tile = Self.finish(.tile, "Tile")
        #expect(
            try Self.floor(Self.plan(forms: Self.form(Self.field(), symbols: ["wall", "room"]), inRoom: inRoom))
                == tile)
        // The symbol may follow the fields.
        #expect(
            try Self.floor(Self.plan(forms: "<form>\(Self.field())<symbol id=\"room\"/></form>", inRoom: inRoom))
                == tile)
        for forms in [
            Self.form(Self.field(), symbols: ["wall"]),
            Self.form(Self.field() + "<category id=\"room\"/>", symbols: []),
            Self.form(Self.field(type: "titleLabel")), "",
        ] {
            #expect(try Self.floor(Self.plan(forms: forms, inRoom: inRoom)) == nil, "\(forms)")
        }
        #expect(
            try Self.floor(
                Self.plan(inRoom: inRoom).replacingOccurrences(
                    of: "<EmbeddedSymbols>.*</EmbeddedSymbols>", with: "", options: .regularExpression)) == nil)
    }

    @Test func theFieldNamedFloorTypeIsTheOne() throws {
        let other = Self.field(
            "Made-up Condition", id: "qcustomfield.aaaa1111q2",
            options: "<option value=\"Tile\"><name>Hardwood</name></option>")
        let heading = Self.field("Floor Type", id: "qfield_title.aaaa1111", type: "titleLabel", options: "")
        let inRoom =
            "<values><value key=\"qcustomfield.aaaa1111q2\">Tile</value><value key=\"\(Self.key)\">Tile</value></values>"
        #expect(
            try Self.floor(Self.plan(forms: Self.form(heading + other + Self.field()), inRoom: inRoom))
                == Self.finish(.tile, "Tile"))
        // Two so named, in two forms: the first in the file.
        let second = Self.form(Self.field(id: "qcustomfield.aaaa1111q2"))
        #expect(
            try Self.floor(Self.plan(forms: Self.form(Self.field()) + second, inRoom: Self.values("Tile")))
                == Self.finish(.tile, "Tile"))
        #expect(
            try Self.floor(Self.plan(forms: second + Self.form(Self.field()), inRoom: Self.values("Tile"))) == nil)
    }

    /// Without the name, the only list counts when it offers a floor MagicPlan names; one of several never does.
    @Test func anUnnamedListCountsOnlyAloneAndWithAKnownOption() throws {
        let inRoom = Self.values("Tile")
        for name in [nil, "Made-up Bodenbelag"] {
            #expect(
                try Self.floor(Self.plan(forms: Self.form(Self.field(name)), inRoom: inRoom))
                    == Self.finish(.tile, "Tile"))
            let unknown = Self.field(name, options: "<option value=\"Tile\"><name>Made-up Good</name></option>")
            #expect(try Self.floor(Self.plan(forms: Self.form(unknown), inRoom: inRoom)) == nil)
            let two = Self.field(name) + Self.field(name, id: "qcustomfield.aaaa1111q2")
            #expect(try Self.floor(Self.plan(forms: Self.form(two), inRoom: inRoom)) == nil)
        }
    }

    // MARK: The room

    /// The finish changes nothing else: the gaps, the values to measure, the problems and the log are the same.
    @Test func aFloorTypeAsksNothing() throws {
        let with = try Self.found(Self.plan(inRoom: Self.values("Tile")))
        let without = try Self.found(Self.plan())
        #expect(with.extracted.room.surfaces != nil)
        #expect(with.extracted.room.annotationGaps == without.extracted.room.annotationGaps)
        #expect(with.unconfirmed == without.unconfirmed && with.proposals == without.proposals)
        #expect(with.issues == without.issues && with.extracted.log == without.extracted.log)
        var bare = with.extracted.room
        bare.surfaces = nil
        #expect(bare == without.extracted.room)
    }

    /// Version 3 is what a floor finish takes; the room's own ID takes 8, with or without one.
    @Test func theRoomIsWrittenAtTheVersionItsContentsTake() throws {
        let xml = Self.plan(inRoom: Self.values("Tile"))
        #expect(try Self.found(xml).extracted.room.schemaVersion == 8)
        let anonymous = try Self.found(xml.replacingOccurrences(of: "uid=\"r\"", with: "uid=\"\"")).extracted.room
        #expect(anonymous.sourceUID == nil && anonymous.schemaVersion == 3)
    }

    @Test func aRoomThatDoesNotValidateKeepsItsFloor() throws {
        let xml = Self.plan(inRoom: Self.values("Tile")).replacingOccurrences(
            of: "width=\"0.8\"", with: "width=\"nan\"")
        let found = try Self.found(xml)
        #expect(!found.issues.isEmpty && found.extracted.room.surfaces?.floor == Self.finish(.tile, "Tile"))
    }

    /// The record keeps the found room's floor, and the house room has it.
    @Test func theFloorIsKeptInTheRecordAndTheHouse() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        let rooms = try ["living-rect", "bedroom-rect"].map { try fixtureCatalog.room($0).validated() }
        let plan = directory.appending(path: "export")
        try SyntheticMagicPlanExport.withTraps(rooms).write(to: plan)
        let library = ImportLibrary(house: house)
        let record = try library.create(from: plan, at: Date(timeIntervalSince1970: 1_790_000_000))
        let stored = try library.record(record.id)
        #expect(stored.schemaVersion == 1 && stored.rooms == record.rooms)
        #expect(
            stored.rooms.map(\.room.surfaces?.floor?.kind) == [.wood, .carpet, .tile, .concrete, .other, nil, .wood])

        let index = try #require(stored.rooms.firstIndex { $0.name == "Made-up Hall" })
        let found = stored.rooms[index]
        #expect(found.adjoining?.isEmpty == false)
        let added = try library.add(
            index, of: record.id, name: "Hall", ceilingHeight: found.room.ceilingHeight, roomType: .other)
        let room = try house.store(forRoom: added.slug).room()
        #expect(room.surfaces == RoomSurfaces(floor: Self.finish(.tile, "Tile")))
        // The closet came with the hall, and its own floor type did not: a closet has no finish.
        #expect(room.closets?.count == 1)
    }
}
