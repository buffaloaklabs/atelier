import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The closet sheet's fields and every reason they cannot be saved (decision 1439), over `bedroom-closets`, whose
/// closet-1 is a reach-in behind closetDoor-1 on wall-3 and closet-2, "Walk-in", stands behind closetDoor-2 on wall-4.
struct ClosetFormTests {
    let bedroom: Room
    let living: Room

    init() throws {
        bedroom = try fixtureCatalog.room("bedroom-closets").validated()
        living = try fixtureCatalog.room("living-rect").validated()
    }

    private func changing(_ closetID: String, in room: Room) throws -> ClosetForm {
        ClosetForm.changing(try #require(room.closet(closetID)), in: room)
    }

    /// The bedroom with closet-1's ceiling at `height`, as a room stored before decision 1430 may have it.
    private func bedroom(closet1Ceiling height: Double) throws -> Room {
        var room = bedroom
        room.closets?[0].ceilingHeight = height
        return try room.validated()
    }

    /// The bedroom with closet-1 L-shaped.
    private func bedroomWithLShape(ceiling: Double = 2.44) throws -> Room {
        var room = bedroom
        room.closets?[0].ceilingHeight = ceiling
        room.closets?[0].outline = [
            Vec2(x: 3.774, z: 3.81), Vec2(x: 4.384, z: 3.81), Vec2(x: 4.384, z: 2.6), Vec2(x: 4.984, z: 2.6),
            Vec2(x: 4.984, z: 1.99), Vec2(x: 3.774, z: 1.99),
        ]
        return try room.validated()
    }

    // MARK: Adding

    @Test func addingBehindAnExistingDoorStartsCenteredAndTwoFeetDeep() throws {
        var room = bedroom
        room.closets?.removeFirst()
        let form = ClosetForm.adding(to: room, behind: "closetDoor-1", onWall: nil)
        #expect(form.closetID == nil && form.name.isEmpty && form.isRectangle)
        #expect(form.door == .existing(openingID: "closetDoor-1"))
        #expect(abs(form.width.original - (1.52 + 0.3048)) < 1e-9)
        #expect(form.left.text == "0′ 6″")
        #expect(form.depth.text == "2′ 0″")
        #expect(form.wall.text == "0′ 4½″")
        #expect(form.ceiling.original == room.ceilingHeight)
        #expect(form.problem(in: room) == nil)

        let answer = try #require(form.answer(in: room))
        guard case .addCloset(let closet, door: nil) = answer else {
            Issue.record("not an added closet behind an existing door: \(answer)")
            return
        }
        #expect(closet.openingIDs == ["closetDoor-1"])
        #expect(closet.origin == .annotated)
        #expect(closet.name == nil)
        #expect(try room.answering(answer).closets?.count == 2)
    }

    @Test func addingWithANewDoorCentersItOnTheWall() throws {
        let form = ClosetForm.adding(to: living, behind: nil, onWall: "wall-2")
        let answer = try #require(form.answer(in: living))
        guard case .addCloset(let closet, let door?) = answer else {
            Issue.record("not an added closet with a new door: \(answer)")
            return
        }
        #expect(door == NewClosetDoor(wallID: "wall-2", offset: (4.27 - 0.762) / 2, width: 0.762, height: 2.032))
        #expect(form.newDoor(in: living) == door)
        #expect(closet.openingIDs.isEmpty)
        let answered = try living.answering(answer)
        #expect(answered.closets?.count == 1)
        #expect(answered.closets?.first?.openingIDs == ["closetDoor-1"])
        #expect(answered.openings.last?.kind == .closetDoor)
        #expect(answered.openings.count == living.openings.count + 1)
    }

    /// living-rect's wall-1 has a window where a centered door would go.
    @Test func aNewDoorStartsOnTheFirstFreeWallWhenNoneIsNamed() throws {
        let form = ClosetForm.adding(to: living, behind: nil, onWall: nil)
        guard case .new(let wallID, _, let width) = form.door else {
            Issue.record("not a new door")
            return
        }
        #expect(ClosetForm.adding(to: living, behind: nil, onWall: "wall-1").problem(in: living) != nil)
        #expect(wallID == "wall-2")
        #expect(width.text == "2′ 6″")
        #expect(form.problem(in: living) == nil)
    }

    /// The dining room's cabinet run stands where a door centered on wall-1 would go.
    @Test func aNewDoorStartsOnAWallWithNoBuiltInsInFrontOfIt() throws {
        let kitchen = try fixtureCatalog.room("dining-cabinets").validated()
        let behind = ClosetForm.adding(to: kitchen, behind: nil, onWall: "wall-1")
        #expect(behind.problem(in: kitchen) == nil && behind.answer(in: kitchen) != nil)
        #expect(
            behind.blockedDoorNote(in: kitchen)
                == "baseCabinet-3, baseCabinet-4, wallCabinet-3 and tallCabinet-1 would stand in front of the new door."
        )
        let form = ClosetForm.adding(to: kitchen, behind: nil, onWall: nil)
        let wallID = try #require(form.newDoor(in: kitchen)?.wallID)
        #expect(wallID != "wall-1" && form.problem(in: kitchen) == nil && form.blockedDoorNote(in: kitchen) == nil)
        #expect(kitchen.walls.first { $0.id != "wall-1" && isFree($0, in: kitchen) }?.id == wallID)

        // A free wall behind built-ins is still better than one where the closet cannot be saved.
        var full = kitchen
        full.openings = kitchen.walls.dropFirst().map { wall in
            Opening(
                id: "window-\(wall.id)", kind: .window, wallID: wall.id, offset: 0.2, width: wall.length - 0.4,
                sillHeight: 0.8, height: 1)
        }
        #expect(ClosetForm.adding(to: full, behind: nil, onWall: nil) == behind)
    }

    private func isFree(_ wall: Wall, in room: Room) -> Bool {
        ClosetForm.adding(to: room, behind: nil, onWall: wall.id).problem(in: room) == nil
    }

    /// What hangs above the door is not in its way, and an existing door gets no note.
    @Test func onlyWhatStandsBeforeTheNewDoorIsNamed() throws {
        var room = living
        func cabinet(_ id: String, at z: Double, elevation: Double?) -> FixedFeature {
            FixedFeature(
                id: id, kind: elevation == nil ? .baseCabinet : .wallCabinet,
                footprint: OrientedBox(
                    center: room.wall("wall-1")!.start + Vec2(x: 0.165, z: z), width: 0.6, depth: 0.33, yawDegrees: 90),
                height: 0.3, blocksFloor: elevation == nil, elevation: elevation)
        }
        room.fixedFeatures = [
            cabinet("wallCabinet-1", at: 0.5, elevation: 2.05), cabinet("baseCabinet-1", at: 0.5, elevation: nil),
            cabinet("baseCabinet-2", at: 1.1, elevation: nil),
        ]
        room.schemaVersion = room.lowestSchemaVersion
        room = try room.validated()
        var form = ClosetForm.adding(to: room, behind: nil, onWall: "wall-1")
        form.door = .new(wallID: "wall-1", offset: LengthEntry(0.05), width: LengthEntry(0.7))
        #expect(form.blockedDoorNote(in: room) == "baseCabinet-1 would stand in front of the new door.")
        // Past the end of one and up to the start of the next: touching is not in front.
        form.door = .new(wallID: "wall-1", offset: LengthEntry(1.4), width: LengthEntry(0.05))
        #expect(form.blockedDoorNote(in: room) == nil)
        #expect(ClosetForm.changing(bedroom.closets![0], in: bedroom).blockedDoorNote(in: bedroom) == nil)
    }

    @Test func aNewDoorStartsOnTheFirstWallWhenNoWallIsFree() throws {
        var full = living
        full.openings = living.walls.enumerated().map { index, wall in
            Opening(
                id: "window-\(index + 1)", kind: .window, wallID: wall.id, offset: 0.2, width: wall.length - 0.4,
                sillHeight: 0.8, height: 1)
        }
        let form = ClosetForm.adding(to: full, behind: nil, onWall: nil)
        #expect(form == ClosetForm.adding(to: full, behind: nil, onWall: "wall-1"))
        #expect(form.problem(in: full) == "The door would overlap window-1.")
    }

    /// A standard door does not fit under a lower wall, and no field gives the door's height, so it starts at the wall's.
    @Test(arguments: [(1.98, "6′ 6″"), (2.03, "6′ 8″"), (2.44, "6′ 8″")])
    func aNewDoorIsNoTallerThanItsWall(wallHeight: Double, tall: String) throws {
        var room = living
        room.ceilingHeight = wallHeight
        for index in room.walls.indices { room.walls[index].height = wallHeight }
        for index in room.openings.indices {
            room.openings[index].height = room.openings[index].sillHeight > 0 ? 1 : 1.9
        }
        room = try room.validated()
        var form = ClosetForm.adding(to: room, behind: nil, onWall: "wall-2")
        #expect(form.problem(in: room) == nil)
        #expect(form.newDoor(in: room)?.height == min(RoomAnswer.standardDoorHeight, wallHeight))
        #expect(
            form.newDoorNote(in: room)
                == "The new door is \(tall) tall. It stays in the room if the closet is removed later. Say how it opens "
                + "with Fill In… in the inspector.")
        let answer = try #require(form.answer(in: room))
        #expect(try room.answering(answer).openings.last?.height == min(RoomAnswer.standardDoorHeight, wallHeight))
        // The note keeps to the wall while a length is being typed, and the ceiling is still checked.
        form.ceiling.text = "6′ 0″"
        #expect(
            form.problem(in: room) == "The ceiling has to be at least as high as the top of the new door (\(tall)).")
        form.door = .new(wallID: "wall-2", offset: LengthEntry(0), width: LengthEntry(0))
        #expect(form.newDoorNote(in: room)?.hasPrefix("The new door is \(tall) tall.") == true)
        #expect(ClosetForm.changing(bedroom.closets![0], in: bedroom).newDoorNote(in: bedroom) == nil)
    }

    @Test func freeDoorsLeaveOutEveryDoorAClosetNames() throws {
        #expect(ClosetForm.freeDoors(in: bedroom).isEmpty)
        var room = bedroom
        room.closets?.removeFirst()
        #expect(ClosetForm.freeDoors(in: room).map(\.id) == ["closetDoor-1"])
        // A passage may lead into a closet; a door or a window may not.
        let lShaped = try fixtureCatalog.room("living-l-shaped")
        #expect(ClosetForm.freeDoors(in: lShaped).map(\.id) == ["passage-1"])
    }

    // MARK: Changing

    @Test func changingAClosetReadsItsOwnLengths() throws {
        let form = try changing("closet-2", in: bedroom)
        #expect(form.closetID == "closet-2" && form.name == "Walk-in" && form.isRectangle)
        #expect(form.door == .existing(openingID: "closetDoor-2"))
        for (entry, length) in [
            (form.left, 0.20), (form.width, 1.60), (form.depth, 1.80), (form.wall, 0.114), (form.ceiling, 2.44),
        ] {
            #expect(abs(entry.original - length) < 1e-9)
            #expect(!entry.isEdited)
        }
    }

    @Test(arguments: ["closet-1", "closet-2"])
    func anUneditedFormAnswersWithTheSameOutline(_ closetID: String) throws {
        let form = try changing(closetID, in: bedroom)
        #expect(form.problem(in: bedroom) == nil)
        #expect(form.answer(in: bedroom) == .setCloset(try #require(bedroom.closet(closetID))))
    }

    @Test func aDeeperClosetKeepsItsFrontFaceAndDoors() throws {
        var form = try changing("closet-1", in: bedroom)
        form.depth.text = "0.90 m"
        let closet = try #require(form.closet(in: bedroom))
        let corners = [
            Vec2(x: 3.774, z: 3.81), Vec2(x: 3.774, z: 1.99), Vec2(x: 4.674, z: 1.99), Vec2(x: 4.674, z: 3.81),
        ]
        #expect(closet.outline.count == 4)
        #expect(corners.allSatisfy { corner in closet.outline.contains { $0.distance(to: corner) < 1e-9 } })
        #expect(closet.openingIDs == ["closetDoor-1"])
        #expect(form.answer(in: bedroom) == .setCloset(closet))
    }

    @Test func aNameIsTrimmedAndAnEmptyOneIsNone() throws {
        var form = try changing("closet-2", in: bedroom)
        form.name = "  Linen closet "
        #expect(form.closet(in: bedroom)?.name == "Linen closet")
        form.name = "  "
        let closet = try #require(form.closet(in: bedroom))
        #expect(closet.name == nil)
    }

    @Test func aShapeThatIsNoRectangleChangesOnlyNameAndCeiling() throws {
        let room = try bedroomWithLShape()
        let stored = try #require(room.closet("closet-1"))
        var form = ClosetForm.changing(stored, in: room)
        #expect(!form.isRectangle)
        #expect(form.answer(in: room) == .setCloset(stored))
        // The four lengths are not read, whatever they hold.
        form.depth.text = "nonsense"
        form.name = "Linen closet"
        form.ceiling.text = "7′ 0″"
        var expected = stored
        expected.name = "Linen closet"
        expected.ceilingHeight = 7 * 0.3048
        let answer = try #require(form.answer(in: room))
        #expect(answer == .setCloset(expected))
        #expect(throws: Never.self) { try room.answering(answer) }
        #expect(form.depthNote(in: room) == nil)
    }

    /// The importer rounds outlines, so a stored closet may start a hair in front of its wall, and its door reach a hair
    /// past its side. What nobody edited is no problem.
    @Test func aStoredClosetAHairOffItsWallCanBeRenamed() throws {
        var room = bedroom
        room.closets?[0].outline = [
            Vec2(x: 3.655, z: 3.81), Vec2(x: 4.384, z: 3.81), Vec2(x: 4.384, z: 2.145), Vec2(x: 3.655, z: 2.145),
        ]
        room = try room.validated()
        var form = try changing("closet-1", in: room)
        #expect(form.wall.original < 0 && form.left.original < 0)
        form.name = "Linen closet"
        #expect(form.problem(in: room) == nil)
        #expect(form.answer(in: room) != nil)
        form.depth.text = "3′ 0″"
        #expect(form.problem(in: room) == nil)
    }

    // MARK: Why it cannot be saved

    struct BadEntry: Sendable, CustomTestStringConvertible {
        var testDescription: String
        var room: Room
        var form: ClosetForm
        var words: String
    }

    static let badEntries: [BadEntry] = {
        // The fixtures load, or every test here fails.
        // swift-format-ignore: NeverUseForceTry
        let bedroom = try! fixtureCatalog.room("bedroom-closets").validated()
        // swift-format-ignore: NeverUseForceTry
        let living = try! fixtureCatalog.room("living-rect").validated()
        // swift-format-ignore: NeverUseForceTry
        let lShaped = try! fixtureCatalog.room("living-l-shaped").validated()

        func change(_ name: String, _ words: String, _ edit: (inout ClosetForm) -> Void) -> BadEntry {
            var form = ClosetForm.changing(bedroom.closets![0], in: bedroom)
            edit(&form)
            return BadEntry(testDescription: name, room: bedroom, form: form, words: words)
        }
        func add(
            _ name: String, to room: Room = living, on wallID: String = "wall-2", offset: String? = nil,
            doorWidth: String? = nil, _ words: String, _ edit: (inout ClosetForm) -> Void = { _ in }
        ) -> BadEntry {
            var form = ClosetForm.adding(to: room, behind: nil, onWall: wallID)
            if case .new(let wallID, var offsetEntry, var widthEntry) = form.door {
                if let offset { offsetEntry.text = offset }
                if let doorWidth { widthEntry.text = doorWidth }
                form.door = .new(wallID: wallID, offset: offsetEntry, width: widthEntry)
            }
            edit(&form)
            return BadEntry(testDescription: name, room: room, form: form, words: words)
        }

        return [
            change("no depth", "Enter the depth as a length, such as 2′ 0″.") { $0.depth.text = "two feet" },
            change("zero depth", "Enter the depth as a length, such as 2′ 0″.") { $0.depth.text = "0′ 0″" },
            change("a depth of next to nothing", "Enter the depth as a length, such as 2′ 0″.") {
                $0.depth.text = "0.0001 mm"
            },
            change("no width", "Enter the width as a length, such as 2′ 0″.") { $0.width.text = "" },
            change("no left", "Enter the distance left of the door as a length, such as 2′ 0″.") {
                $0.left.text = "-6″"
            },
            change("zero wall", "Enter the wall thickness as a length, such as 2′ 0″.") { $0.wall.text = "0″" },
            change("no ceiling", "Enter the ceiling as a length, such as 2′ 0″.") { $0.ceiling.text = "8" },
            add("no offset", offset: "x", "Enter the distance from the wall's right end as a length, such as 2′ 0″."),
            add("zero door", doorWidth: "0″", "Enter the door width as a length, such as 2′ 0″."),
            add("past the wall's end", offset: "12′ 0″", "The door doesn't fit on wall-2, which is 14′ 0″ long."),
            add("over a window", on: "wall-1", "The door would overlap window-1."),
            change(
                "too narrow", "The closet has to reach across closetDoor-1. Make it wider or change Left of the door."
            ) { $0.width.text = "3′ 0″" },
            change(
                "too far left",
                "The closet has to reach across closetDoor-1. Make it wider or change Left of the door."
            ) { $0.left.text = "4′ 0″" },
            add(
                "too narrow for a new door",
                "The closet has to reach across the new door. Make it wider or change Left of the door."
            ) { $0.width.text = "1′ 0″" },
            change(
                "a low ceiling", "The ceiling has to be at least as high as the top of closetDoor-1 (6′ 8″)."
            ) { $0.ceiling.text = "6′ 0″" },
            add(
                "a ceiling under a new door",
                "The ceiling has to be at least as high as the top of the new door (6′ 8″)."
            ) { $0.ceiling.text = "6′ 7½″" },
            change("a high ceiling", "The ceiling can't be higher than 32′ 9½″.") { $0.ceiling.text = "33′ 0″" },
            change(
                "a thick wall", "The wall between the room and the closet can't be thicker than 1′ 11½″."
            ) { $0.wall.text = "2′ 0″" },
            change(
                "a wall of a mile", "The wall between the room and the closet can't be thicker than 1′ 11½″."
            ) { $0.wall.text = "5280′" },
            change(
                "a closet a mile deep",
                "The closet can't reach that far from the room. Enter a smaller width, depth or distance left of the "
                    + "door."
            ) { $0.depth.text = "5280′" },
            add("around the room's corner", to: lShaped, on: "wall-5", "The closet would reach into the room.") {
                $0.width.text = "6′ 0″"
            },
            add("beside the walk-in", to: bedroom, on: "wall-4", offset: "1.2 m", "The closet would overlap Walk-in."),
        ]
    }()

    @Test(arguments: badEntries) func everyBadEntrySaysWhyInWords(_ entry: BadEntry) throws {
        #expect(entry.form.problem(in: entry.room) == entry.words)
        #expect(entry.form.answer(in: entry.room) == nil)
        #expect(!entry.words.contains("/"))
    }

    /// 3.96 m rounds to 13′ 0″, a hair longer than the wall is, so the sentence rounds down.
    @Test(arguments: [("0′ 0″", "13′ 0″"), ("10′ 6″", "2′ 6″")])
    func aWallsLengthIsNeverTheOneTyped(offset: String, doorWidth: String) throws {
        let wall = try #require(bedroom.walls.first { abs($0.length - 3.96) < 1e-9 })
        var form = ClosetForm.adding(to: bedroom, behind: nil, onWall: wall.id)
        guard case .new(let wallID, var offsetEntry, var widthEntry) = form.door else {
            Issue.record("not a new door")
            return
        }
        offsetEntry.text = offset
        widthEntry.text = doorWidth
        form.door = .new(wallID: wallID, offset: offsetEntry, width: widthEntry)
        #expect(
            form.problem(in: bedroom) == "The door doesn't fit on \(wall.id), which is 12′ 11½″ long.")
    }

    @Test func aPassageThatIsTheMainEntryIsRefusedInWords() throws {
        let dining = try fixtureCatalog.room("dining-rect").validated()
        #expect(dining.mainEntryID == "passage-1")
        let form = ClosetForm.adding(to: dining, behind: "passage-1", onWall: nil)
        #expect(
            form.problem(in: dining)
                == "passage-1 is the room's main entry, and a closet door or a passage into a closet cannot be one: "
                + "choose another main entry first.")
        #expect(form.answer(in: dining) == nil)
    }

    @Test func theHighestCeilingAndThickestWallAsShownAreAccepted() throws {
        var form = try changing("closet-1", in: bedroom)
        form.ceiling.text = "32′ 9½″"
        form.wall.text = "1′ 11½″"
        #expect(form.problem(in: bedroom) == nil)
        #expect(form.answer(in: bedroom) != nil)
    }

    /// Whatever a door's height, the ceiling the sentence shows is one the form then takes.
    @Test(arguments: [2.03, 2.032, 2.035, 2.0375, 2.04, 2.1, 2.13])
    func typingTheCeilingShownClearsTheProblem(top: Double) throws {
        var room = bedroom
        room.openings[1].height = top
        room = try room.validated()
        var form = try changing("closet-1", in: room)
        form.ceiling.text = "6′ 0″"
        let words = try #require(form.problem(in: room))
        let open = try #require(words.firstIndex(of: "("))
        let close = try #require(words.lastIndex(of: ")"))
        form.ceiling.text = String(words[words.index(after: open)..<close])
        #expect(form.problem(in: room) == nil, "\(words)")
        #expect(Length.parse(form.ceiling.text).map { $0 - top < 0.0127 } == true)
        let answer = try #require(form.answer(in: room))
        #expect(throws: Never.self) { try room.answering(answer) }
    }

    /// A ceiling of 2.028 m and a door 2.03 m high both read 6′ 8″.
    @Test func aCeilingShortByMillimetersShowsNoSecondLength() throws {
        let room = try bedroom(closet1Ceiling: 2.028)
        var form = try changing("closet-1", in: room)
        #expect(form.ceiling.text == "6′ 8″")
        #expect(
            form.problem(in: room) == "The ceiling has to be at least as high as the top of closetDoor-1.")
        form.ceiling.text = "6′ 8½″"
        #expect(form.problem(in: room) == nil)
        #expect(form.answer(in: room) != nil)
    }

    @Test(arguments: [true, false])
    func aStoredClosetLowerThanItsDoorSaysSoUntilItsCeilingIsRaised(isRectangle: Bool) throws {
        let room = try isRectangle ? bedroom(closet1Ceiling: 1.9) : bedroomWithLShape(ceiling: 1.9)
        var form = try changing("closet-1", in: room)
        #expect(form.isRectangle == isRectangle)
        #expect(form.ceiling.original == 1.9)
        form.name = "Linen closet"
        #expect(
            form.problem(in: room) == "The ceiling has to be at least as high as the top of closetDoor-1 (6′ 8″).")
        #expect(form.answer(in: room) == nil)

        form.ceiling.text = "7′ 0″"
        #expect(form.problem(in: room) == nil)
        let answer = try #require(form.answer(in: room))
        guard case .setCloset = answer else {
            Issue.record("not a changed closet: \(answer)")
            return
        }
        let changed = try #require(try room.answering(answer).closet("closet-1"))
        #expect(changed.name == "Linen closet")
        #expect(abs(changed.ceilingHeight - 7 * 0.3048) < 1e-9)
        #expect(changed.outline == room.closet("closet-1")?.outline)
    }

    @Test func whatTheRoomNoLongerHasIsNamed() throws {
        let form = try changing("closet-1", in: bedroom)
        #expect(form.problem(in: living) == "The room has no 'closet-1'.")
        #expect(form.closet(in: living) == nil)
        #expect(form.answer(in: living) == nil)
    }

    // MARK: The note under Depth

    @Test func aDoorWiderThanTheClosetIsDeepIsNotedAndStillSaves() throws {
        var form = try changing("closet-2", in: bedroom)
        #expect(form.depthNote(in: bedroom) == nil)
        form.depth.text = "2′ 0″"
        #expect(
            form.depthNote(in: bedroom)
                == "closetDoor-2 swings into the closet and is wider (2′ 6″) than the closet is deep (2′ 0″).")
        #expect(form.problem(in: bedroom) == nil)
        #expect(form.answer(in: bedroom) != nil)
        // closetDoor-1 slides.
        var sliding = try changing("closet-1", in: bedroom)
        sliding.depth.text = "1′ 0″"
        #expect(sliding.depthNote(in: bedroom) == nil)
    }

    @Test func aPairOfDoorsIsNotedByItsLeaves() throws {
        var room = bedroom
        room.openings[1].swing = DoorSwing(style: .hinged, direction: .outward, leaves: .pair)
        room = try room.validated()
        var form = try changing("closet-1", in: room)
        // Each leaf is 0.76 m, and the closet 0.61 m deep.
        #expect(
            form.depthNote(in: room)
                == "closetDoor-1's doors swing into the closet, and each is wider (2′ 6″) than the closet is deep "
                + "(2′ 0″).")
        form.depth.text = "3′ 0″"
        #expect(form.depthNote(in: room) == nil)
        // Into the room, they do not matter.
        room.openings[1].swing?.direction = .inward
        #expect(try changing("closet-1", in: room).depthNote(in: room) == nil)
    }

    /// A person in the room sees the wall's start on the right (decision 1456).
    @Test func aMissingOffsetNamesTheWallsEnd() throws {
        var form = ClosetForm.adding(to: living, behind: nil, onWall: "wall-2")
        guard case .new(let wallID, var offset, let width) = form.door else {
            Issue.record("not a new door")
            return
        }
        offset.text = ""
        form.door = .new(wallID: wallID, offset: offset, width: width)
        let problem = try #require(form.problem(in: living))
        #expect(problem.contains("distance from the wall's right end"))
        #expect(DoorText.fromWallStart == "From the wall's right end")
    }

    // MARK: Items a change would leave behind

    private func layouts() throws -> [(name: String, layout: Layout)] {
        try ["good", "dresser-in-walk-in"].map {
            ($0, try fixtureCatalog.layout(room: "bedroom-closets", variant: $0))
        }
    }

    @Test func aChangeThatStrandsAnItemNamesTheLayout() throws {
        var form = try changing("closet-2", in: bedroom)
        form.depth.text = "0.61 m"
        let answered = try bedroom.answering(try #require(form.answer(in: bedroom)))
        let stranded = ClosetForm.stranded(from: bedroom, to: answered, layouts: try layouts())
        #expect(stranded?.variant == "dresser-in-walk-in")
        #expect(stranded?.itemIDs == ["dresser-2"])
    }

    @Test func aChangeThatKeepsEveryItemStrandsNone() throws {
        var form = try changing("closet-2", in: bedroom)
        form.depth.text = "7′ 0″"
        let answered = try bedroom.answering(try #require(form.answer(in: bedroom)))
        #expect(ClosetForm.stranded(from: bedroom, to: answered, layouts: try layouts()) == nil)
    }
}
