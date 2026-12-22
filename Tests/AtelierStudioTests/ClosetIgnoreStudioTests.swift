import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Ignoring a closet's finding in the studio: the session, its words, a report's change and a room update's IDs
/// (decisions 1400, 1404 and 1412).
struct ClosetIgnoreStudioTests {
    private static let date = Date(timeIntervalSince1970: 1_797_883_200)

    private static func dresser(_ id: String, x: Double, depth: Double = 0.45, height: Double = 0.8) -> PlacedItem {
        PlacedItem(
            id: id, kind: .dresser, name: id, size: ItemSize(width: 0.9, depth: depth, height: height),
            position: Vec2(x: x, z: 2.2), yawDegrees: 270, placedBy: .user)
    }

    private static func layout(_ items: [PlacedItem]) -> Layout {
        Layout(
            id: "hall-main", roomID: "hall", name: "Hall", items: items, zones: [],
            provenance: LayoutProvenance(path: .handAuthored, createdAt: date))
    }

    /// `room` in a project of its own, its `main` variant holding `layout`, open in a session.
    private static func withSession(
        _ layout: Layout, _ body: (inout EditSession, ProjectStore) throws -> Void
    ) throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(
            at: directory.appending(path: "Hall.atelier"), name: "Made-up Hall", room: ClosetSamples.hallWithCloset())
        try store.save(layout: layout, variant: "main")
        var session = try EditSession.open(
            store: store, variant: "main", room: try PreparedRoom(store.room()), profiles: [])
        try body(&session, store)
    }

    private static func failure(_ rule: RuleID, in closetID: String?, _ report: RuleReport) -> FindingIdentity? {
        zip(report.findings, report.findingIdentities)
            .first { $0.0.ruleID == rule && $0.0.status == .fail && $0.0.closetID == closetID }?.1
    }

    /// Dressers on both sides of `door-6`: ignoring the closet's failure leaves the room's failing, is one undoable step,
    /// and an update never gives the closet's ID to something new.
    @Test func ignoringAClosetsFindingLeavesTheRooms() throws {
        try Self.withSession(Self.layout([Self.dresser("dresser-1", x: 5.6), Self.dresser("dresser-2", x: 6.6)])) {
            session, store in
            let original = session.layout
            let identity = try #require(Self.failure("doorApproachClear", in: "closet-1", session.report))
            let operation = try #require(session.ignoreOperation(for: identity, note: "It fits.", at: Self.date))
            guard case .applied(let delta) = try session.apply(operation, at: Self.date) else {
                Issue.record("The ignore was refused.")
                return
            }
            #expect(session.report.finding(identity)?.status == .ignored)
            #expect(Self.failure("doorApproachClear", in: nil, session.report) != nil)
            #expect(delta.findings.first { $0.identity == identity }?.change == .unchanged)

            let row = try #require(IgnoredFindingRows.rows(layout: session.layout, report: session.report).first)
            #expect(row.state == .ignored && row.finding?.closetID == "closet-1")
            #expect(IgnoredFindingText.subject(row.ignore) == "closet-1 · door-6 · dresser-2")
            #expect(
                IgnoredFindingText.popoverTitle(try #require(row.finding))
                    == "Ignore \(RuleCatalog.displayName(of: "doorApproachClear")) for closet-1 · door-6?")

            #expect(RoomUpdater.usedIDs(store).contains("closet-1"))
            #expect(try session.undo())
            #expect(session.layout == original)
        }
    }

    /// The problems stored are those the closet's own items make, not the nearer top of a cabinet that stands in the
    /// wall and is the room's.
    @Test func theProblemsAreReadInTheCloset() throws {
        var lamp = Self.dresser("table-lamp-1", x: 6.5)
        lamp.kind = .tableLamp
        lamp.size = ItemSize(width: 0.2, depth: 0.2, height: 0.4)
        lamp.elevation = 1.0
        lamp.mount = .surface
        let items = [
            Self.dresser("dresser-1", x: 6.05, depth: 1.1, height: 0.95), Self.dresser("dresser-2", x: 6.6), lamp,
        ]
        try Self.withSession(Self.layout(items)) { session, _ in
            let identity = try #require(Self.failure("surfaceSupported", in: "closet-1", session.report))
            guard
                case .ignoreFinding(let ignore)? = session.ignoreOperation(for: identity, note: nil, at: Self.date)
            else {
                Issue.record("There was nothing to ignore.")
                return
            }
            #expect(ignore.problems == ["above dresser-2"])
        }
    }

    /// The closet's ID alone is enough of a subject, and a dormant ignore on a closet since removed keeps its ID used.
    @Test func aDormantClosetIgnoreKeepsItsWordsAndItsID() throws {
        let ignore = IgnoredFinding(
            identity: FindingIdentity(
                ruleID: "balance", key: "", itemIDs: [], openingIDs: [], featureIDs: [], closetID: "closet-7"),
            ignoredAt: Self.date)
        #expect(IgnoredFindingText.subject(ignore) == "closet-7")
        var layout = Self.layout([Self.dresser("dresser-1", x: 3)])
        layout.ignoredFindings = [ignore]
        layout.schemaVersion = Layout.ignoredFindingsSchemaVersion
        try Self.withSession(layout) { session, store in
            let rows = IgnoredFindingRows.rows(layout: session.layout, report: session.report)
            #expect(rows.map(\.state) == [.dormant])
            #expect(RoomUpdater.usedIDs(store).contains("closet-7"))
        }
    }

    /// The same failure in the room and in the closet are two findings to a report's change.
    @Test func aDeltaPairsAFindingWithinItsRegion() throws {
        let room = try PreparedRoom(ClosetSamples.hallWithCloset())
        func report(_ items: [PlacedItem]) -> RuleReport {
            RuleCatalog.standard.evaluate(prepared: room, layout: Self.layout(items))
        }
        let delta = ReportDelta(
            before: report([Self.dresser("dresser-2", x: 8.0)]), after: report([Self.dresser("dresser-2", x: 5.9)]))
        let changes = delta.findings.filter { ($0.after ?? $0.before)?.ruleID == "containment" }.map(\.change)
        #expect(changes.contains(.newHardFailure) && changes.contains(.fixed), "\(changes)")
    }
}
