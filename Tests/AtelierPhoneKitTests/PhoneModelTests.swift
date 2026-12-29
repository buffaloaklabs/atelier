import AtelierCore
import AtelierStudio
import AtelierUSD
import Foundation
import Testing

@testable import AtelierPhoneKit

/// The phone over made-up houses in temporary folders.
@MainActor
struct PhoneModelTests {
    let folder: URL
    let house: House
    let source: FolderHouseSource
    let defaults: UserDefaults

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "phone-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        house = try FixtureHouse.build(at: folder.appending(path: "Made-up"), catalog: FixtureCatalog())
        source = FolderHouseSource(root: folder)
        defaults = try #require(UserDefaults(suiteName: "phone-\(UUID().uuidString)"))
    }

    private func model(_ source: FolderHouseSource? = nil) -> PhoneModel {
        PhoneModel(
            source: source ?? self.source, defaults: defaults,
            sceneFolder: folder.appending(path: "scenes-\(UUID().uuidString)"))
    }

    /// Gives `armchair-1` in `living-rect` a piece with a made-up model, and returns the model's file.
    private func placeModel() async throws -> URL {
        let store = try house.store(forRoom: "living-rect")
        var layout = try store.layout(variant: "good")
        let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        let catalog = PieceCatalog(house: house)
        let made = folder.appending(path: "chair.usdz")
        try SyntheticPieceModel.write(
            [.init(min: [-0.4, 0, -0.4], max: [0.4, 0.8, 0.4], color: [0.4, 0.3, 0.2])], to: made)
        let piece = try #require(try catalog.pieces().first { $0.kind == layout.items[index].kind })
        _ = try catalog.attachModel(from: made, to: piece.id)
        layout.items[index].pieceID = piece.id
        try store.save(layout: layout, variant: "good")
        return try catalog.modelURL(for: try #require(try catalog.piece(piece.id))).get()
    }

    /// Marks `file` as written by a build newer than one that reads `version`.
    private func makeNewer(_ file: URL, than version: Int) throws {
        var object = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        object["schemaVersion"] = version + 1
        try JSONSerialization.data(withJSONObject: object).write(to: file)
    }

    @Test func listsTheHousesRooms() async throws {
        let model = model()
        await model.start()
        #expect(model.phase == .ready)
        #expect(model.house?.name == "Fixture House")
        #expect(model.house?.rooms.map(\.id) == (try house.manifest().rooms))
        #expect(model.open == nil)
    }

    @Test func saysWhenICloudIsOffOrHoldsNoHouse() async throws {
        let off = model(FolderHouseSource(root: nil))
        await off.start()
        #expect(off.phase == .noCloud)
        let empty = folder.appending(path: "empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let none = model(FolderHouseSource(root: empty))
        await none.start()
        #expect(none.phase == .noHouse)
    }

    @Test func aHouseThatArrivesLaterIsShown() async throws {
        let empty = folder.appending(path: "later")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        let source = FolderHouseSource(root: empty)
        let model = model(source)
        await model.start()
        try FileManager.default.copyItem(at: house.url, to: empty.appending(path: "Made-up"))
        source.onChange?()
        await model.settle()
        #expect(model.phase == .ready)
    }

    @Test func opensTheActiveLayoutAndSwitches() async throws {
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        #expect(model.open?.variant == "good")
        model.select(variant: "no-lamps")
        await model.settle()
        #expect(model.open?.variant == "no-lamps")
        #expect(model.open?.layout == (try house.store(forRoom: "living-rect").layout(variant: "no-lamps")))
    }

    @Test func followsAnEditMadeOnTheMac() async throws {
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        try house.store(forRoom: "living-rect").setActiveVariant("no-lamps")
        source.onChange?()
        await model.settle()
        #expect(model.open?.variant == "no-lamps")
        #expect(model.open?.activeVariant == "no-lamps")
    }

    @Test func aRoomRemovedOnTheMacCloses() async throws {
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        var manifest = try house.manifest()
        manifest.rooms.removeAll { $0 == "living-rect" }
        try ContractCoding.encoder.encode(manifest).write(to: house.url.appending(path: "house.json"))
        source.onChange?()
        await model.settle()
        #expect(model.selectedRoom == nil)
        #expect(model.open == nil)
    }

    @Test func aHouseThatCannotBeReadForAMomentStays() async throws {
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        try Data("{".utf8).write(to: house.url.appending(path: "house.json"))
        source.onChange?()
        await model.settle()
        #expect(model.phase == .ready)
        #expect(model.open?.slug == "living-rect")
    }

    @Test func reopensTheLastRoom() async throws {
        let first = model()
        await first.start()
        first.select(room: "living-rect")
        let second = model()
        await second.start()
        #expect(second.open?.slug == "living-rect")
    }

    @Test func drawsTheRoomIn3DOnceUntilItChanges() async throws {
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        #expect(model.scene == nil)
        model.show(.room3D)
        await model.settle()
        #expect(model.scene3D == .ready)
        let first = try #require(model.scene)
        #expect(FileManager.default.fileExists(atPath: first.file.path))
        model.show(.plan)
        model.show(.room3D)
        await model.settle()
        #expect(model.scene == first)
        model.select(variant: "no-lamps")
        await model.settle()
        #expect(model.scene != first)
        #expect(model.scene3D == .ready)
    }

    /// Leaving 3D while another layout is being drawn must not leave the old scene standing for the new layout.
    @Test func aCanceledDrawingIsDrawnAgain() async throws {
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        model.show(.room3D)
        await model.settle()
        model.show(.plan)
        model.select(variant: "no-lamps")
        await model.settle()
        model.show(.room3D)
        model.show(.plan)
        model.show(.room3D)
        await model.settle()
        #expect(model.scene?.key.hasSuffix("|no-lamps") == true)
    }

    @Test func aModelThatHasNotArrivedIsABoxThenIsTriedAgain() async throws {
        let file = try await placeModel()
        source.unreachable = [file.lastPathComponent]

        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        model.show(.room3D)
        await model.settle()
        #expect(source.fetched.contains { $0.lastPathComponent == file.lastPathComponent })
        #expect(model.scene?.notes.contains { $0.contains("has not arrived from iCloud") } == true)
        #expect(model.scene?.awaitsModels == true)
        source.unreachable = []
        model.show(.room3D)
        await model.settle()
        #expect(model.scene?.notes.contains { $0.contains("has not arrived") } == false)
        #expect(model.scene?.awaitsModels == false)
    }

    /// A piece's model keeps its name when the Mac replaces it, so only the file's version tells.
    @Test func aReplacedModelIsDrawnAgain() async throws {
        let model = model()
        let file = try await placeModel()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        model.show(.room3D)
        await model.settle()
        let first = try #require(model.scene)
        source.onChange?()
        await model.settle()
        #expect(model.scene == first)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: file.path)
        source.onChange?()
        await model.settle()
        #expect(model.scene != first)
        // Drawn from an older copy, it is asked for again at the next change.
        source.stale = [file.lastPathComponent]
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 2)], ofItemAtPath: file.path)
        source.onChange?()
        await model.settle()
        let older = model.scene
        #expect(older != nil)
        source.stale = []
        source.onChange?()
        await model.settle()
        #expect(model.scene != older)
    }

    /// A file that is not here is never read, and what needs it opens when it comes.
    @Test func whatHasNotArrivedOpensWhenItDoes() async throws {
        source.unreachable = ["house.json"]
        let model = model()
        await model.start()
        guard case .failed(let reason) = model.phase else {
            Issue.record("\(model.phase)")
            return
        }
        #expect(reason.contains("still arriving"))
        source.unreachable = ["no-lamps.json"]
        source.onChange?()
        await model.settle()
        #expect(model.phase == .ready)
        model.select(room: "living-rect")
        await model.settle()
        #expect(model.open?.variant == "good")
        source.unreachable = ["good.json"]
        source.onChange?()
        await model.settle()
        #expect(model.open?.variant == "good")
        model.select(room: "bedroom-rect")
        await model.settle()
        #expect(model.open == nil)
        #expect(model.roomProblem?.contains("still arriving") == true)
        source.unreachable = []
        source.onChange?()
        await model.settle()
        #expect(model.open?.slug == "bedroom-rect")
        #expect(model.roomProblem == nil)
    }

    /// One room still in iCloud leaves the others open, and pieces that have not arrived are boxes.
    @Test func whatIsMissingKeepsOnlyItselfClosed() async throws {
        let file = try await placeModel()
        source.unreachable = ["catalog.json", "import.json"]
        let model = model()
        await model.start()
        #expect(model.phase == .ready)
        model.select(room: "living-rect")
        model.show(.room3D)
        await model.settle()
        #expect(model.scene3D == .ready)
        #expect(model.scene?.notes.contains { $0.contains("pieces have not arrived") } == true)
        #expect(model.scene?.awaitsModels == true)
        #expect(!source.fetched.contains(file))
        source.unreachable = []
        source.onChange?()
        await model.settle()
        #expect(model.scene?.notes.contains { $0.contains("have not arrived") } == false)

        let slug = "living-rect"
        let absent = PathKey.of(try house.store(forRoom: slug).url.appending(path: "project.json"))
        let index = try HouseIndex.read(at: house.url, absent: [absent])
        #expect(index.rooms.filter { $0.problem != nil }.map(\.id) == [slug])
        #expect(throws: NotArrived.self) {
            try OpenRoom.read(house: house.url, slug: slug, variant: nil, absent: [absent])
        }
    }

    /// A layout chosen while it is still in iCloud says so, and choosing the one shown again takes the choice back
    /// (decision 1627).
    @Test func aChosenLayoutThatHasNotArrivedSaysSo() async throws {
        source.unreachable = ["no-lamps.json"]
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        #expect(model.layoutProblem == nil)
        model.select(variant: "no-lamps")
        await model.settle()
        #expect(model.open?.variant == "good")
        #expect(model.layoutProblem?.hasPrefix("no-lamps is still arriving from iCloud") == true)
        model.select(variant: "good")
        await model.settle()
        #expect(model.layoutProblem == nil)
        source.unreachable = []
        source.onChange?()
        await model.settle()
        #expect(model.open?.variant == "good")
    }

    /// Left alone, the choice is kept: the layout opens when it arrives and the line goes. Until then the layout shown
    /// follows the Mac's edits.
    @Test func aChosenLayoutOpensWhenItArrives() async throws {
        source.unreachable = ["no-lamps.json"]
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        model.select(variant: "no-lamps")
        await model.settle()
        let store = try house.store(forRoom: "living-rect")
        var edited = try store.layout(variant: "good")
        edited.items.removeAll { $0.id == "armchair-1" }
        try store.save(layout: edited, variant: "good")
        source.onChange?()
        await model.settle()
        #expect(model.open?.variant == "good")
        #expect(model.open?.layout.items.map(\.id) == edited.items.map(\.id))
        #expect(model.layoutProblem != nil)
        source.unreachable = []
        source.onChange?()
        await model.settle()
        #expect(model.open?.variant == "no-lamps")
        #expect(model.layoutProblem == nil)
    }

    /// A chosen layout that cannot be read says so too, and names the layout.
    @Test func aChosenLayoutThatCannotBeReadSaysSo() async throws {
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        let file = try house.store(forRoom: "living-rect").url.appending(path: "designs/no-lamps.json")
        try Data("{".utf8).write(to: file)
        model.select(variant: "no-lamps")
        await model.settle()
        #expect(model.open?.variant == "good")
        #expect(model.layoutProblem?.hasPrefix("no-lamps can’t be shown") == true)
        model.select(room: "bedroom-rect")
        #expect(model.layoutProblem == nil)
    }

    /// The layout shown, saved by a newer Drawing Room than this one reads, stays and says it is out of date, with no
    /// layout to stay on; it goes on once it can be read (decision 1987).
    @Test func aLayoutFromANewerDrawingRoomSaysSo() async throws {
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        let shown = try #require(model.open)
        let file = try house.store(forRoom: "living-rect").url.appending(path: "designs/good.json")
        let readable = try Data(contentsOf: file)
        try Data("{".utf8).write(to: file)
        source.onChange?()
        await model.settle()
        #expect(model.layoutProblem == nil)
        try readable.write(to: file)
        try makeNewer(file, than: Layout.currentSchemaVersion)
        source.onChange?()
        await model.settle()
        #expect(model.open == shown)
        #expect(model.layoutProblem?.contains("newer Drawing Room") == true)
        #expect(!model.awaitsAnotherLayout)
        try readable.write(to: file)
        source.onChange?()
        await model.settle()
        #expect(model.layoutProblem == nil)
    }

    /// A room or a house a newer Drawing Room wrote says so too, over what was read before it (decision 1987).
    @Test func aRoomOrHouseFromANewerDrawingRoomSaysSo() async throws {
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        let shown = try #require(model.open)
        let file = try house.store(forRoom: "living-rect").url.appending(path: "room.json")
        let readable = try Data(contentsOf: file)
        try makeNewer(file, than: Room.currentSchemaVersion)
        source.onChange?()
        await model.settle()
        #expect(model.open == shown)
        #expect(model.layoutProblem?.contains("newer Drawing Room") == true)
        #expect(model.houseProblem == nil)
        try readable.write(to: file)
        source.onChange?()
        await model.settle()
        #expect(model.layoutProblem == nil)

        let list = house.url.appending(path: "house.json")
        let readableList = try Data(contentsOf: list)
        try makeNewer(list, than: HouseManifest.currentSchemaVersion)
        source.onChange?()
        await model.settle()
        #expect(model.phase == .ready)
        #expect(model.open == shown)
        #expect(model.houseProblem?.contains("newer Drawing Room") == true)
        #expect(model.layoutProblem?.contains("newer Drawing Room") == true)
        try readableList.write(to: list)
        source.onChange?()
        await model.settle()
        #expect(model.houseProblem == nil)
        #expect(model.layoutProblem == nil)
    }

    /// A catalog that is here and cannot be read is not said to lack the pieces (decision 1988).
    @Test(arguments: [true, false]) func aCatalogThatCannotBeReadSaysSo(isNewer: Bool) async throws {
        _ = try await placeModel()
        let catalog = house.url.appending(path: "pieces/catalog.json")
        if isNewer {
            try makeNewer(catalog, than: PieceList.currentSchemaVersion)
        } else {
            try Data("{".utf8).write(to: catalog)
        }
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        model.show(.room3D)
        await model.settle()
        let notes = try #require(model.scene?.notes)
        #expect(!notes.contains { $0.contains("which the catalog does not hold") })
        #expect(notes.filter { $0.contains("pieces cannot be read") }.count == 1)
        #expect(notes.contains { $0.contains("newer Drawing Room") } == isNewer)
        #expect(model.scene?.awaitsModels == false)
    }

    /// A model that arrives after its fetch gave up, while the scene is being written, is drawn without waiting for
    /// another change (decision 1628).
    @Test func aModelThatArrivesWhileDrawingIsDrawn() async throws {
        let file = try await placeModel()
        source.unreachable = [file.lastPathComponent]
        let source = source
        let model = PhoneModel(
            source: source, defaults: defaults, sceneFolder: folder.appending(path: "scenes"),
            writeScene: { open, missing, folder in
                await MainActor.run { source.unreachable = [] }
                return try RoomScene.write(open, missing: missing, in: folder)
            })
        await model.start()
        model.select(room: "living-rect")
        model.show(.room3D)
        await model.settle()
        #expect(model.scene3D == .ready)
        #expect(model.scene?.awaitsModels == false)
    }

    /// One layout's scene never stands under another's name while the other's is made (decision 1629).
    @Test func anotherLayoutsSceneIsNotShown() async throws {
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        model.show(.room3D)
        await model.settle()
        #expect(model.scene?.key == model.open?.sceneKey)
        model.show(.plan)
        model.select(variant: "no-lamps")
        await model.settle()
        model.show(.room3D)
        #expect(model.scene == nil)
        // Back to the first before the second is drawn: it is drawn again, not taken for the scene shown.
        model.show(.plan)
        model.select(variant: "good")
        await model.settle()
        model.show(.room3D)
        await model.settle()
        #expect(model.scene3D == .ready)
        #expect(model.scene?.key == model.open?.sceneKey)
    }

    /// A house that turns up later never replaces the one shown, now or at the next launch (decision 1630).
    @Test func aSecondHouseDoesNotReplaceTheOneShown() async throws {
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        let first = model.house?.url
        _ = try FixtureHouse.build(at: folder.appending(path: "Aardvark"), catalog: FixtureCatalog())
        source.onChange?()
        await model.settle()
        #expect(model.houses.map(\.lastPathComponent) == ["Aardvark", "Made-up"])
        #expect(model.house?.url == first)
        #expect(model.open?.slug == "living-rect")
        let again = self.model()
        await again.start()
        #expect(again.house?.url.lastPathComponent == "Made-up")
    }

    /// A file the house names and iCloud has not listed yet is still arriving, not missing (decision 1631).
    @Test func aFileNotListedYetIsStillArriving() async throws {
        let file = try await placeModel()
        let store = try house.store(forRoom: "bedroom-rect")
        try FileManager.default.removeItem(at: store.url.appending(path: "project.json"))
        let index = try HouseIndex.read(at: house.url)
        let problem = try #require(index.rooms.first { $0.id == "bedroom-rect" }?.problem)
        #expect(problem.contains("still arriving"))
        #expect(!problem.contains("/"))
        #expect(throws: NotArrived.self) {
            try OpenRoom.read(house: house.url, slug: "bedroom-rect", variant: nil)
        }

        let model = model()
        await model.start()
        model.select(room: "living-rect")
        model.show(.room3D)
        await model.settle()
        #expect(model.scene?.awaitsModels == false)
        try FileManager.default.removeItem(at: file)
        source.onChange?()
        await model.settle()
        #expect(model.scene?.awaitsModels == true)
        #expect(model.scene?.notes.filter { $0.contains("is drawn as a box") }.count == 1)
        try FileManager.default.removeItem(at: house.url.appending(path: "pieces/catalog.json"))
        source.onChange?()
        await model.settle()
        #expect(model.open?.hasCatalog == false)
        #expect(model.scene?.awaitsModels == true)
    }

    /// A house without a catalog whose layout names no piece waits for nothing.
    @Test func aLayoutWithoutPiecesNeedsNoCatalog() async throws {
        try? FileManager.default.removeItem(at: house.url.appending(path: "pieces/catalog.json"))
        let model = model()
        await model.start()
        model.select(room: "bedroom-rect")
        model.show(.room3D)
        await model.settle()
        #expect(model.open?.layout.items.contains { $0.pieceID != nil } == false)
        #expect(model.scene?.awaitsModels == false)
        #expect(model.scene?.notes.contains { $0.contains("have not arrived") } == false)
    }

    /// Going back and forth never writes two scenes at once, and ends on the last one asked for.
    @Test func exportsWaitForEachOther() async throws {
        let model = model()
        await model.start()
        model.select(room: "living-rect")
        await model.settle()
        for _ in 0..<4 {
            model.show(.room3D)
            await Task.yield()
            model.show(.plan)
        }
        model.show(.room3D)
        await model.settle()
        #expect(model.scene3D == .ready)
        #expect(model.scene != nil)
    }

    @Test func aHouseThatCannotBeReadCanBeLeftAgain() async throws {
        let broken = folder.appending(path: "Zebra")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: broken.appending(path: "house.json"))
        let model = model()
        await model.start()
        #expect(model.houses.map(\.lastPathComponent) == ["Made-up", "Zebra"])
        let first = try #require(model.chosenHouse)
        model.chooseHouse(model.houses[1])
        await model.settle()
        #expect(model.house == nil)
        #expect(model.chosenHouse == model.houses[1])
        model.chooseHouse(first)
        await model.settle()
        #expect(model.phase == .ready)
        // Changing one's mind before the other house is read ends on the last one picked.
        model.chooseHouse(model.houses[1])
        model.chooseHouse(first)
        await model.settle()
        #expect(model.house?.url == first)
    }

    @Test func keepsTwoSceneFilesAtMost() async throws {
        let scenes = folder.appending(path: "scenes")
        let model = PhoneModel(source: source, defaults: defaults, sceneFolder: scenes)
        await model.start()
        model.show(.room3D)
        for room in ["living-rect", "bedroom-rect", "office-small", "dining-rect"] {
            model.select(room: room)
            await model.settle()
            #expect(model.scene3D == .ready)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scenes.path).count == 2)
    }

    /// Looking at rooms both ways leaves every file of the house as it was, and adds none.
    @Test func neverWritesToTheHouse() async throws {
        func contents() throws -> [String: Data] {
            var files: [String: Data] = [:]
            for path in try FileManager.default.subpathsOfDirectory(atPath: house.url.path) {
                files[path] = (try? Data(contentsOf: house.url.appending(path: path))) ?? Data()
            }
            return files
        }
        let before = try contents()
        let model = model()
        await model.start()
        for room in ["living-rect", "bedroom-closets"] {
            model.select(room: room)
            await model.settle()
            model.show(.room3D)
            await model.settle()
            #expect(model.scene3D == .ready)
            model.show(.plan)
        }
        #expect(try contents() == before)
    }
}
