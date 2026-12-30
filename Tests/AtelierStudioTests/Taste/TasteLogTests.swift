import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The taste log's files in a temporary folder (decisions 1243 and 1244), and the stand-in beside them.
struct TasteLogTests {
    private static let date = Date(timeIntervalSince1970: 1_797_000_000.125)
    private static let readings = TendencyReadings([.floated: 0.75, .plants: 2])
    private static let snapshot = TasteSnapshot(
        digest: String(repeating: "a", count: 64), profileID: "japandi", readings: readings, plainScore: 0.82,
        ruleScores: ["balance": 0.5, "wallAnchoring": 1])
    private static let product = TasteEvent.Product(kind: .sofa, maker: "Harbor & Pine", typicalOf: ["japandi"])

    static let kinds: [TasteEvent.Kind] = [
        .kept(snapshot, run: "run-1"),
        .discarded(snapshot, run: "run-1"),
        .handEdited(
            TasteEvent.HandEdit(
                run: "run-1", before: readings, after: TendencyReadings(), operations: ["rotate", "move", "move"],
                itemKinds: [.sofa, .armchair, .sofa])),
        .rated(TasteEvent.Rating(stars: 4, note: "Calm.\nThe rug is \"right\".", snapshot: snapshot)),
        .rated(TasteEvent.Rating(stars: nil, note: "", snapshot: snapshot, evalRun: "made-up-run")),
        .suggestionUsed(product),
        .suggestionDismissed(TasteEvent.Product(kind: .rug, maker: nil, typicalOf: [])),
        .suggestionShownAgain(TasteEvent.Product(kind: .rug, maker: nil, typicalOf: [])),
        .pieceStyleChosen(
            TasteEvent.PieceStyleChoice(kind: .armchair, typical: ["japandi"], compatible: ["scandinavian"])),
        .pieceThumb(TasteEvent.PieceThumb(kind: .sofa, maker: "Made-Up", typicalOf: ["japandi"], isUp: false)),
        .pieceThumb(TasteEvent.PieceThumb(kind: .sofa, maker: nil, typicalOf: [], isUp: nil)),
    ]

    private static func event(_ kind: TasteEvent.Kind = kinds[0], room: String = "living-rect") -> TasteEvent {
        TasteEvent(
            date: date, house: TasteHouseKey.of(houseName: "Made-up House"), room: room, roomType: .livingRoom,
            variant: "japandi-20261205-1432", kind: kind)
    }

    /// A `taste/` folder that does not exist yet, in a temporary folder.
    private func missingFolder() throws -> URL { try temporaryDirectory().appending(path: "data/taste") }

    private func appendText(_ text: String, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    /// `event` as a line, changed by `change`.
    private func line(_ event: TasteEvent, _ change: (inout [String: Any]) -> Void = { _ in }) throws -> String {
        var object = try #require(
            JSONSerialization.jsonObject(with: ContractCoding.encoder.encode(event)) as? [String: Any])
        change(&object)
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self) + "\n"
    }

    // MARK: - The log

    @Test(arguments: kinds)
    func eachEventRoundTrips(_ kind: TasteEvent.Kind) throws {
        let log = TasteLog(directory: try missingFolder())
        let event = Self.event(kind)
        try log.append(event)
        #expect(try log.events() == TasteEventsRead(events: [event], skipped: 0))
    }

    @Test func anEventsFieldsAreBesideItsType() throws {
        let data = try ContractCoding.encoder.encode(Self.event(.suggestionUsed(Self.product)))
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let kind = try #require(object["kind"] as? [String: Any])
        #expect(Set(kind.keys) == ["type", "kind", "maker", "typicalOf"])
        #expect(kind["type"] as? String == "suggestionUsed")
        #expect(object["schemaVersion"] as? Int == 1)
    }

    @Test func aHandEditsNamesAreSortedAndUnique() {
        guard case .handEdited(let edit) = Self.kinds[2] else {
            Issue.record("not a hand edit")
            return
        }
        #expect(edit.operations == ["move", "rotate"])
        #expect(edit.itemKinds == [.armchair, .sofa])
    }

    @Test func appendsAreLinesAndReadInOrder() throws {
        let folder = try missingFolder()
        let log = TasteLog(directory: folder)
        let rooms = ["b", "a", "c"]
        for room in rooms { try log.append(Self.event(room: room)) }
        #expect(try log.events().events.map(\.room) == rooms)
        let text = try String(contentsOf: folder.appending(path: "choices.jsonl"), encoding: .utf8)
        #expect(text.hasSuffix("\n"))
        #expect(text.split(separator: "\n").count == 3)
    }

    @Test func aMissingFolderReadsAsEmptyAndIsNotCreated() throws {
        let folder = try missingFolder()
        let log = TasteLog(directory: folder)
        #expect(try log.events() == TasteEventsRead(events: [], skipped: 0))
        #expect(try log.ratings() == TasteRatings())
        #expect(try log.learned() == LearnedTargets())
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func damagedLinesAreSkippedAndCounted() throws {
        let folder = try missingFolder()
        let log = TasteLog(directory: folder)
        let file = folder.appending(path: "choices.jsonl")
        try log.append(Self.event(room: "first"))
        try appendText(try line(Self.event()) { $0["kind"] = ["type": "madeUpLater"] }, to: file)
        try appendText(try line(Self.event()) { $0["schemaVersion"] = 2 }, to: file)
        try log.append(Self.event(room: "second"))
        try appendText("{\"date\":\"2026-12", to: file)
        let read = try log.events()
        #expect(read.events.map(\.room) == ["first", "second"])
        #expect(read.skipped == 3)
    }

    /// The torn line is dropped, so the next event is whole and is the only one after the first.
    @Test func anAppendNeverJoinsATornLine() throws {
        let folder = try missingFolder()
        let log = TasteLog(directory: folder)
        let file = folder.appending(path: "choices.jsonl")
        try log.append(Self.event(room: "first"))
        try appendText("{\"date\":\"2026-12", to: file)
        try log.append(Self.event(room: "second"))
        let read = try log.events()
        #expect(read.events.map(\.room) == ["first", "second"])
        #expect(read.skipped == 0)

        // A file that holds a torn line alone.
        try Data("{\"da".utf8).write(to: file)
        try log.append(Self.event(room: "third"))
        #expect(try log.events() == TasteEventsRead(events: [Self.event(room: "third")], skipped: 0))
    }

    @Test func concurrentAppendsKeepWholeLines() async throws {
        let log = TasteLog(directory: try missingFolder())
        try await withThrowingTaskGroup(of: Void.self) { group in
            for task in 0..<8 {
                group.addTask {
                    for index in 0..<50 { try log.append(Self.event(room: "room-\(task)-\(index)")) }
                }
            }
            try await group.waitForAll()
        }
        let read = try log.events()
        #expect(read.events.count == 400)
        #expect(Set(read.events.map(\.room)).count == 400)
        #expect(read.skipped == 0)
    }

    @Test func aSymlinkedLogIsRefused() throws {
        let folder = try temporaryDirectory()
        let elsewhere = try temporaryDirectory().appending(path: "elsewhere.jsonl")
        try Data().write(to: elsewhere)
        let file = folder.appending(path: "choices.jsonl")
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: elsewhere)
        let log = TasteLog(directory: folder)
        do throws(TasteStoreError) {
            try log.append(Self.event())
            Issue.record("the append was not refused")
        } catch {
            guard case .unwritable(let path, _) = error else {
                Issue.record("\(error)")
                return
            }
            #expect(path == file.path)
        }
        #expect(try Data(contentsOf: elsewhere).isEmpty)
    }

    /// What a store's error says of the file it names.
    private enum Refusal { case newer, unreadable, unwritable }

    /// Checks that `body` throws `refusal` for `file`.
    private func expect(
        _ refusal: Refusal, for file: URL, sourceLocation: SourceLocation = #_sourceLocation,
        _ body: () throws(TasteStoreError) -> Void
    ) {
        do throws(TasteStoreError) {
            try body()
            Issue.record("nothing was refused", sourceLocation: sourceLocation)
        } catch {
            let (found, path): (Refusal, String) =
                switch error {
                case .newer(let path): (.newer, path)
                case .unreadable(let path, _): (.unreadable, path)
                case .unwritable(let path, _): (.unwritable, path)
                }
            #expect(found == refusal, "\(error)", sourceLocation: sourceLocation)
            #expect(path == file.path, sourceLocation: sourceLocation)
        }
    }

    /// Each link's target is a file the store would read were it in the folder.
    @Test func aSymlinkedFileIsNeitherReadNorWritten() throws {
        let source = try temporaryDirectory()
        let whole = TasteLog(directory: source)
        try whole.append(Self.event())
        try whole.setRating(Self.entry(4), forKey: "key")
        try whole.writeLearned(Self.learned)
        for name in ["choices.jsonl", "ratings.json", "learned.json"] {
            let folder = try temporaryDirectory()
            let file = folder.appending(path: name)
            let target = source.appending(path: name)
            let bytes = try Data(contentsOf: target)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
            let log = TasteLog(directory: folder)
            switch name {
            case "choices.jsonl": expect(.unreadable, for: file) { () throws(TasteStoreError) in _ = try log.events() }
            case "ratings.json":
                expect(.unreadable, for: file) { () throws(TasteStoreError) in _ = try log.ratings() }
                expect(.unreadable, for: file) { () throws(TasteStoreError) in
                    try log.setRating(Self.entry(2), forKey: "key")
                }
            default:
                expect(.unreadable, for: file) { () throws(TasteStoreError) in _ = try log.learned() }
                expect(.unreadable, for: file) { () throws(TasteStoreError) in
                    try log.writeLearned(LearnedTargets())
                }
            }
            #expect(try Data(contentsOf: target) == bytes)
            // The link is still there, not replaced by a file.
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: file.path) == target.path)
        }
    }

    @Test func aSymlinkedLockIsRefused() throws {
        let folder = try temporaryDirectory()
        let target = try temporaryDirectory().appending(path: "elsewhere")
        let bytes = Data("made up".utf8)
        try bytes.write(to: target)
        let lock = folder.appending(path: ".lock")
        try FileManager.default.createSymbolicLink(at: lock, withDestinationURL: target)
        let log = TasteLog(directory: folder)
        expect(.unreadable, for: lock) { () throws(TasteStoreError) in _ = try log.events() }
        expect(.unwritable, for: lock) { () throws(TasteStoreError) in try log.append(Self.event()) }
        expect(.unwritable, for: lock) { () throws(TasteStoreError) in try log.writeLearned(Self.learned) }
        #expect(try Data(contentsOf: target) == bytes)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [".lock"])
    }

    // MARK: - The ratings

    private static func entry(_ stars: Int, note: String = "") -> TasteRatings.Entry {
        TasteRatings.Entry(stars: stars, note: note, digest: String(repeating: "b", count: 64), ratedAt: date)
    }

    @Test func ratingsAreSetReplacedAndCleared() throws {
        let key = TasteRatings.key(house: "0123456789abcdef", room: "living-rect", variant: "good")
        #expect(key == "0123456789abcdef/living-rect/good")
        let stores: [any TasteRecording] = [TasteLog(directory: try missingFolder()), StandInTasteLog()]
        for store in stores {
            try store.setRating(Self.entry(3), forKey: key)
            try store.setRating(Self.entry(2), forKey: "other")
            try store.setRating(Self.entry(5, note: "Made up."), forKey: key)
            #expect(try store.ratings().ratings == [key: Self.entry(5, note: "Made up."), "other": Self.entry(2)])
            try store.setRating(nil, forKey: key)
            #expect(try store.ratings().ratings == ["other": Self.entry(2)])
        }
    }

    /// `ratings.json` holds the owner's notes, so it and `learned.json` are the owner's alone to read, as the log is, also
    /// over a file an earlier build wrote for all to read; and no temporary file stays behind.
    @Test func filesWrittenWholeAreTheOwnersAlone() throws {
        let folder = try temporaryDirectory()
        let names = ["learned.json", "ratings.json"]
        let log = TasteLog(directory: folder)
        func write(_ stars: Int) throws {
            try log.setRating(Self.entry(stars), forKey: "key")
            try log.writeLearned(LearnedTargets())
        }
        func modes() throws -> [Int?] {
            try names.map {
                try FileManager.default.attributesOfItem(atPath: folder.appending(path: $0).path)[.posixPermissions]
                    as? Int
            }
        }
        try write(3)
        #expect(try modes() == [0o600, 0o600])
        for name in names {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o644], ofItemAtPath: folder.appending(path: name).path)
        }
        try write(4)
        #expect(try modes() == [0o600, 0o600])
        #expect(try log.ratings().ratings["key"]?.stars == 4)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == [".lock"] + names)
    }

    @Test func concurrentRatingsLoseNone() async throws {
        let log = TasteLog(directory: try missingFolder())
        try await withThrowingTaskGroup(of: Void.self) { group in
            for task in 0..<8 {
                group.addTask {
                    for index in 0..<10 { try log.setRating(Self.entry(4), forKey: "\(task)/\(index)") }
                }
            }
            try await group.waitForAll()
        }
        #expect(try log.ratings().ratings.count == 80)
    }

    /// A newer file is refused as newer, whatever its shape, and is not written over.
    @Test func aNewerRatingsFileIsRefused() throws {
        let folder = try temporaryDirectory()
        let file = folder.appending(path: "ratings.json")
        let newer = Data("{\"schemaVersion\": 2, \"stars\": []}".utf8)
        try newer.write(to: file)
        let log = TasteLog(directory: folder)
        #expect(throws: TasteStoreError.newer(path: file.path)) { try log.ratings() }
        #expect(throws: TasteStoreError.newer(path: file.path)) { try log.setRating(Self.entry(4), forKey: "key") }
        #expect(try Data(contentsOf: file) == newer)
    }

    @Test func anUnreadableRatingsFileIsNotWrittenOver() throws {
        let folder = try temporaryDirectory()
        let file = folder.appending(path: "ratings.json")
        let damaged = Data("{\"ratings\": ".utf8)
        try damaged.write(to: file)
        let log = TasteLog(directory: folder)
        expect(.unreadable, for: file) { () throws(TasteStoreError) in
            try log.setRating(Self.entry(4), forKey: "key")
        }
        #expect(try Data(contentsOf: file) == damaged)
    }

    /// A rating is 1 to 5 stars: any other is refused where it is written, and one already in a file is not read.
    @Test(arguments: [0, 6, -1])
    func starsOutsideOneToFiveAreRefused(_ stars: Int) throws {
        let rated = Self.event(.rated(TasteEvent.Rating(stars: stars, note: "", snapshot: Self.snapshot)))
        let folder = try missingFolder()
        let log = TasteLog(directory: folder)
        let choices = folder.appending(path: "choices.jsonl")
        let ratings = folder.appending(path: "ratings.json")
        try log.append(Self.event())
        expect(.unwritable, for: choices) { () throws(TasteStoreError) in try log.append(rated) }
        expect(.unwritable, for: ratings) { () throws(TasteStoreError) in
            try log.setRating(Self.entry(stars), forKey: "key")
        }
        #expect(!FileManager.default.fileExists(atPath: ratings.path))

        try appendText(try line(rated), to: choices)
        #expect(try log.events() == TasteEventsRead(events: [Self.event()], skipped: 1))
        var file = TasteRatings()
        file.ratings["key"] = Self.entry(stars)
        try ContractCoding.encoder.encode(file).write(to: ratings)
        expect(.unreadable, for: ratings) { () throws(TasteStoreError) in _ = try log.ratings() }

        let standIn = StandInTasteLog()
        #expect(throws: TasteStoreError.self) { try standIn.append(rated) }
        #expect(throws: TasteStoreError.self) { try standIn.setRating(Self.entry(stars), forKey: "key") }
        #expect(standIn.appended.isEmpty)
        #expect(try standIn.ratings() == TasteRatings())
    }

    // MARK: - The learned targets

    /// A renamed house's own rooms move, in the ratings and in the log; another house of the same name keeps its rooms,
    /// and every line this build cannot read stays as it is (decision 1481).
    @Test func aRenamedHousesRecordsMoveToItsNewKey() throws {
        let folder = try missingFolder()
        let log = TasteLog(directory: folder)
        let old = TasteHouseKey.of(houseName: "Made-up House")
        let new = TasteHouseKey.of(houseName: "Elm Street")
        func entry(_ stars: Int, after seconds: Double = 0) -> TasteRatings.Entry {
            TasteRatings.Entry(
                stars: stars, note: "", digest: "made-up", ratedAt: Self.date.addingTimeInterval(seconds))
        }
        try log.setRating(entry(4), forKey: "\(old)/living-rect/good")
        try log.setRating(entry(2), forKey: "\(old)/den/good")
        // The house had the new name once before: the later rating of each layout stays.
        try log.setRating(entry(1, after: -60), forKey: "\(new)/living-rect/good")
        try log.setRating(entry(5, after: 60), forKey: "\(new)/living-rect/no-lamps")
        try log.setRating(entry(3), forKey: "\(old)/living-rect/no-lamps")
        let note = #"it said "house":"\#(old)""#
        let quoting = Self.event(.rated(TasteEvent.Rating(stars: 4, note: note, snapshot: Self.snapshot)))
        try log.append(quoting)
        try log.append(Self.event(room: "den"))
        let choices = folder.appending(path: "choices.jsonl")
        try appendText("not JSON\n", to: choices)

        try log.renameHouse(from: old, to: new, rooms: ["living-rect"])
        #expect(
            try log.ratings().ratings == [
                "\(new)/living-rect/good": entry(4), "\(new)/living-rect/no-lamps": entry(5, after: 60),
                "\(old)/den/good": entry(2),
            ])
        var moved = quoting
        moved.house = new
        #expect(try log.events() == TasteEventsRead(events: [moved, Self.event(room: "den")], skipped: 1))
        #expect(try String(contentsOf: choices, encoding: .utf8).hasSuffix("\nnot JSON\n"))

        // Nothing of the house left: neither file is written.
        let before = try Data(contentsOf: choices)
        try log.renameHouse(from: old, to: new, rooms: ["living-rect"])
        #expect(try Data(contentsOf: choices) == before)
    }

    private static let learned: LearnedTargets = {
        let lowness = Tendency(measure: .lowness, minimum: 0.6, maximum: nil)
        let plants = Tendency(measure: .plants, minimum: 1, maximum: nil)
        var learned = LearnedTargets()
        learned.targets = [
            LearnedTargets.Target(
                tendency: lowness, acceptedAt: date, liked: 9, disliked: 5, roomTypes: [.livingRoom])
        ]
        learned.declined = [LearnedTargets.Declined(proposed: plants, sampleCount: 14, declinedAt: date)]
        learned.history = [
            LearnedTargets.Change(action: .accepted, tendency: lowness, date: date),
            LearnedTargets.Change(action: .declined, tendency: plants, date: date),
        ]
        return learned
    }()

    @Test func learnedIsWrittenWhole() throws {
        let folder = try missingFolder()
        let log = TasteLog(directory: folder)
        try log.writeLearned(Self.learned)
        #expect(try log.learned() == Self.learned)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == [".lock", "learned.json"])
        // The playbook's loader reads the same file.
        let data = try Data(contentsOf: folder.appending(path: "learned.json"))
        #expect(try LearnedTargets.parse(data) == Self.learned)

        // Targets that do not validate are not written.
        var twice = Self.learned
        twice.targets += twice.targets
        #expect(throws: TasteStoreError.self) { try log.writeLearned(twice) }
        #expect(try log.learned() == Self.learned)
    }

    @Test func aNewerLearnedFileIsRefused() throws {
        let folder = try temporaryDirectory()
        let file = folder.appending(path: "learned.json")
        let newer = Data("{\"schemaVersion\": 2}".utf8)
        try newer.write(to: file)
        let log = TasteLog(directory: folder)
        #expect(throws: TasteStoreError.newer(path: file.path)) { try log.learned() }
        #expect(throws: TasteStoreError.newer(path: file.path)) { try log.writeLearned(Self.learned) }
        #expect(try Data(contentsOf: file) == newer)
    }

    /// Accepting one target never costs the owner the others in a file this build cannot read. Deleting everything
    /// does not read the file, so it is a way out.
    @Test func anUnreadableLearnedFileIsNotWrittenOver() throws {
        var twice = Self.learned
        twice.targets += twice.targets
        let damaged = [
            Data("{\"targets\": ".utf8), Data("{\"targets\": []}".utf8), try ContractCoding.encoder.encode(twice),
        ]
        for bytes in damaged {
            let folder = try temporaryDirectory()
            let file = folder.appending(path: "learned.json")
            try bytes.write(to: file)
            let log = TasteLog(directory: folder)
            expect(.unreadable, for: file) { () throws(TasteStoreError) in try log.writeLearned(Self.learned) }
            #expect(try Data(contentsOf: file) == bytes)

            try log.deleteHistory(includingLearned: true, at: Self.date)
            #expect(try log.learned() == Self.onlyTheDate)
            try log.writeLearned(Self.learned)
            #expect(try log.learned() == Self.learned)
        }
    }

    // MARK: - Deleting

    /// What `learned.json` holds once everything is deleted at `date`.
    private static let onlyTheDate: LearnedTargets = {
        var learned = LearnedTargets()
        learned.historyDeletedAt = date
        return learned
    }()

    /// The accepted targets and the history stay, and the declined proposals go with the samples they counted.
    @Test func deleteHistoryKeepsLearnedUnlessAsked() throws {
        let stores: [any TasteRecording] = [TasteLog(directory: try missingFolder()), StandInTasteLog()]
        for store in stores {
            try store.append(Self.event())
            try store.setRating(Self.entry(4), forKey: "key")
            try store.writeLearned(Self.learned)
            try store.deleteHistory(includingLearned: false, at: Self.date)
            #expect(try store.events() == TasteEventsRead(events: [], skipped: 0))
            #expect(try store.ratings() == TasteRatings())
            let kept = try store.learned()
            #expect(kept.targets == Self.learned.targets)
            #expect(kept.history == Self.learned.history)
            #expect(kept.declined.isEmpty)
            #expect(kept.historyDeletedAt == Self.date)

            try store.append(Self.event())
            try store.deleteHistory(includingLearned: true, at: Self.date)
            #expect(try store.events().events.isEmpty)
            #expect(try store.learned() == Self.onlyTheDate)
        }
    }

    /// The date is written when nothing was logged or learned yet too, since a run's results may be waiting to count.
    @Test(arguments: [true, false])
    func deletingAnEmptyHistoryKeepsItsDate(includingLearned: Bool) throws {
        let log = TasteLog(directory: try missingFolder())
        try log.deleteHistory(includingLearned: includingLearned, at: Self.date)
        #expect(try log.learned() == Self.onlyTheDate)
        let later = Self.date.addingTimeInterval(60)
        try log.deleteHistory(includingLearned: includingLearned, at: later)
        #expect(try log.learned().historyDeletedAt == later)
    }

    /// A learned file this build cannot read does not keep the log from being deleted.
    @Test func deleteHistoryRemovesTheLogBeforeItReadsLearned() throws {
        let folder = try missingFolder()
        let log = TasteLog(directory: folder)
        try log.append(Self.event())
        let file = folder.appending(path: "learned.json")
        try Data("{\"schemaVersion\": 2}".utf8).write(to: file)
        #expect(throws: TasteStoreError.newer(path: file.path)) {
            try log.deleteHistory(includingLearned: false, at: Self.date)
        }
        #expect(try log.events().events.isEmpty)
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func theStandInKeepsWhatIsAppended() throws {
        let log = StandInTasteLog()
        try log.append(Self.event(room: "a"))
        try log.append(Self.event(room: "b"))
        #expect(log.appended.map(\.room) == ["a", "b"])
        #expect(try log.events().events == log.appended)
    }
}
