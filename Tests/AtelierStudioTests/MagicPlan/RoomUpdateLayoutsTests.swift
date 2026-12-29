import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Every saved layout checked against the updated room (decision 1046).
struct RoomUpdateLayoutsTests {
    private func plan(_ fixture: UpdateTestHouse) throws -> RoomUpdatePlan {
        let old = try fixture.store.room()
        let found = fixture.afterRecord.rooms[0]
        let xml = try #require(fixture.library.planXML(of: fixture.afterRecord.id))
        let reading = FeatureReading.read(
            planXML: xml, floor: try #require(found.floor), room: found.name, found: found.room)
        return RoomUpdatePlan.make(
            old: old, oldUnconfirmed: [], found: found, reading: reading,
            match: RoomUpdateMatch(foundIndex: 0, slug: fixture.slug, how: .sourceUID))
    }

    private func outcome(_ outcomes: [LayoutOutcome], _ name: String) throws -> LayoutOutcome {
        try #require(outcomes.first { $0.variant == name })
    }

    @Test func theSampleLayoutsAreKeptRepairedAndRejected() throws {
        let fixture = try UpdateTestHouse.make()
        defer { fixture.remove() }
        let plan = try plan(fixture)
        #expect(plan.issues.isEmpty)
        let outcomes = RoomUpdateLayouts.check(store: try fixture.store, plan: plan)
        #expect(outcomes.map(\.variant) == ["main", "good", "reading-corner", "blocked-corner"])
        let good = try outcome(outcomes, "good")
        #expect(good.fate == .kept && good.before != nil && good.after != nil)
        let reading = try outcome(outcomes, "reading-corner")
        guard case .saved(let name, let layout, let repaired) = reading.fate else {
            Issue.record("reading-corner was not saved: \(reading.fate)")
            return
        }
        #expect(name == "reading-corner-updated" && repaired)
        #expect(!reading.failures.isEmpty && reading.failures.allSatisfy { $0.contains("armchair-1") })
        let prepared = try PreparedRoom(plan.room)
        #expect(RuleCatalog.standard.evaluate(prepared: prepared, layout: layout, mode: .hardOnly).isValid)
        let blocked = try outcome(outcomes, "blocked-corner")
        guard case .rejected(let reason) = blocked.fate else {
            Issue.record("blocked-corner was not rejected: \(blocked.fate)")
            return
        }
        #expect(reason.contains("doorSwingClear"))
        // The review calls the rule by its name, not its ID.
        let words = RoomUpdateText.layout(blocked, in: plan)
        #expect(words.contains("“Door swing clear” fails") && !words.contains("doorSwingClear"), "\(words)")
    }

    @Test func aFocalPointOnARemovedWindowIsClearedAndTheCopySaved() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        let plan = try plan(fixture)
        let removed = try #require(plan.correspondence.removedOpenings.first)
        var layout = SyntheticMagicPlanUpdate.sampleLayouts(for: plan.before)[0].layout
        layout.zones = [Zone(id: "zone-1", purpose: .reading, focalPoint: .opening(id: removed))]
        let outcomes = RoomUpdateLayouts.check([("view", .success(layout))], taken: ["view"], plan: plan)
        guard case .saved(let name, let saved, let repaired) = outcomes.first?.fate else {
            Issue.record("not saved: \(String(describing: outcomes.first?.fate))")
            return
        }
        #expect(name == "view-updated" && !repaired)
        #expect(saved.zones[0].focalPoint == nil)
        #expect(outcomes[0].changes == ["cleared zone-1's focal point, \(removed) (it is gone)"])
    }

    @Test func aWallPointOnAMovedWallIsProjected() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        let plan = try plan(fixture)
        let south = try #require(
            plan.before.walls.first { abs($0.start.z - 4.88) < 1e-6 && abs($0.end.z - 4.88) < 1e-6 })
        // A point on the south wall's east part, which the split moved 10 cm out.
        let offset = south.start.x > south.end.x ? 0.5 : south.length - 0.5
        var layout = SyntheticMagicPlanUpdate.sampleLayouts(for: plan.before)[0].layout
        layout.zones = [Zone(id: "zone-1", purpose: .reading, focalPoint: .wallPoint(wallID: south.id, offset: offset))]
        let remap = LayoutRemap.remap(layout, plan: plan)
        guard case .wallPoint(let wallID, let projected) = remap.layout.zones[0].focalPoint else {
            Issue.record("no wall point")
            return
        }
        #expect(wallID != south.id && remap.dangling.isEmpty)
        let before = south.segment.point(at: offset)
        let after = try #require(plan.room.wall(wallID)).segment.point(at: projected)
        #expect(abs(before.x - after.x) < 1e-6 && abs(after.z - before.z - 0.10) < 1e-6)
        #expect(remap.changes == ["zone-1's focal point moved onto \(wallID)"])
    }

    @Test func aProposedFinishOnASplitWallIsDroppedAndNamed() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        let plan = try plan(fixture)
        let south = try #require(
            plan.before.walls.first { abs($0.start.z - 4.88) < 1e-6 && abs($0.end.z - 4.88) < 1e-6 })
        var layout = SyntheticMagicPlanUpdate.sampleLayouts(for: plan.before)[0].layout
        layout.proposedSurfaces = RoomSurfaces(wallFinishes: [
            WallFinish(wallID: south.id, finish: .init(kind: .paint, source: .lab))
        ])
        let remap = LayoutRemap.remap(layout, plan: plan)
        #expect(remap.layout.proposedSurfaces == nil)
        #expect(remap.changes == ["\(south.id)'s proposed finish dropped (the wall split)"])
    }

    /// An opening that is gone, and a door that is a passage now (decision 1581).
    @Test func aProposedCoveringThatGoesSaysWhy() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        var plan = try plan(fixture)
        let index = try #require(plan.room.openings.firstIndex { $0.id == "door-1" })
        plan.room.openings[index].kind = .passage
        plan.room.openings[index].swing = nil
        plan.room.openings[index].glazed = nil
        let removed = try #require(plan.correspondence.removedOpenings.first)
        let shade = WindowCovering(type: .roller, source: .lab)
        var layout = SyntheticMagicPlanUpdate.sampleLayouts(for: plan.before)[0].layout
        layout.proposedCoverings = ["door-1", removed].map { OpeningCovering(openingID: $0, covering: shade) }
        let remap = LayoutRemap.remap(layout, plan: plan)
        #expect(remap.layout.proposedCoverings == nil)
        #expect(
            remap.changes == [
                "door-1's proposed covering dropped (it can no longer take a covering)",
                "\(removed)'s proposed covering dropped (it is gone)",
            ])
    }

    @Test func newNamesAreNumberedPastTakenOnesAndCut() {
        #expect(RoomUpdateLayouts.variantName(for: "good", taken: ["good"]) == "good-updated")
        #expect(
            RoomUpdateLayouts.variantName(for: "good", taken: ["good", "good-updated", "good-updated-2"])
                == "good-updated-3")
        let long = String(repeating: "a", count: 90)
        let name = RoomUpdateLayouts.variantName(for: long, taken: [])
        #expect(name.count <= 80)
    }

    @Test func anUnreadableVariantIsListedAndLeft() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        let plan = try plan(fixture)
        let outcomes = RoomUpdateLayouts.check(
            [("broken", .failure(.invalid(file: "designs/broken.json", reason: "made-up")))], taken: ["broken"],
            plan: plan)
        guard case .alreadyUnreadable = outcomes.first?.fate else {
            Issue.record("not listed as unreadable")
            return
        }
    }

    // MARK: Layouts that would no longer open (decision 1955)

    /// The made-up layout `name` with its focal point on the window that the newer plan lacks.
    private func facingTheRemovedWindow(_ name: String, _ plan: RoomUpdatePlan) throws -> Layout {
        let removed = try #require(plan.correspondence.removedOpenings.first)
        var layout = try #require(
            SyntheticMagicPlanUpdate.sampleLayouts(for: plan.before).first { $0.name == name }
        ).layout
        layout.zones = [Zone(id: "zone-1", purpose: .reading, focalPoint: .opening(id: removed))]
        return layout
    }

    /// One that failed a hard rule before, and one that repair cannot clear: each gets a copy that opens and still fails.
    @Test(arguments: [true, false])
    func aLayoutThatWouldNotOpenGetsACopyThatDoes(failedBefore: Bool) throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        let plan = try plan(fixture)
        var layout = try facingTheRemovedWindow("blocked-corner", plan)
        if failedBefore {
            // Half outside the room, in the plan before and after.
            let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
            layout.items[index].position.x += 0.5
        }
        let old = try PreparedRoom(plan.before)
        #expect(
            RuleCatalog.standard.evaluate(prepared: old, layout: layout, mode: .hardOnly).isValid == !failedBefore)
        #expect(throws: ValidationError.self) { try layout.validated(in: plan.room) }
        let outcome = try #require(
            RoomUpdateLayouts.check([("view", .success(layout))], taken: ["view"], plan: plan).first)
        guard case .saved(let name, let copy, let repaired) = outcome.fate else {
            Issue.record("not saved: \(outcome.fate)")
            return
        }
        #expect(name == "view-updated" && !repaired && !outcome.failures.isEmpty && outcome.original == layout)
        #expect(try copy.validated(in: plan.room).zones[0].focalPoint == nil)
        #expect(copy.items == layout.items)
        let line = RoomUpdateText.layout(outcome, in: plan)
        #expect(line.hasPrefix("view: would no longer open, so a copy that does is saved as view-updated: "), "\(line)")
        #expect(line.contains("cleared zone-1's focal point") && line.contains("not repaired, it fails"), "\(line)")
    }

    /// One that failed before and still opens is left as it is (decision 1057).
    @Test func aFailingLayoutThatStillOpensGetsNoCopy() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        let plan = try plan(fixture)
        var layout = try facingTheRemovedWindow("blocked-corner", plan)
        layout.zones = []
        let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        layout.items[index].position.x += 0.5
        let outcomes = RoomUpdateLayouts.check([("view", .success(layout))], taken: ["view"], plan: plan)
        #expect(outcomes.map(\.fate) == [.alreadyInvalid])
    }

    /// When no copy would open either, the review says so, and the sheet shows it as a problem.
    @Test func aLayoutNoCopyOfWhichOpensIsNamed() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        let plan = try plan(fixture)
        var layout = try facingTheRemovedWindow("good", plan)
        layout.zones[0].focalPoint = .item(id: "made-up-gone")
        var review = madeUpReview(of: plan)
        review.layouts = RoomUpdateLayouts.check([("view", .success(layout))], taken: ["view"], plan: plan)
        guard case .willNotOpen(let reason) = review.layouts.first?.fate else {
            Issue.record("not named: \(review.layouts)")
            return
        }
        #expect(reason.contains("made-up-gone") && review.newVariants.isEmpty)
        let lines = RoomUpdateText.layoutsThatWillNotOpen(review)
        #expect(lines.count == 1)
        #expect(lines.first?.hasPrefix("view: will not open after the update, and no copy of it would: ") == true)
        let sections = RoomUpdateText.sections(review)
        #expect(sections.last?.label == "Layouts" && sections.last?.parts == lines)
        // Named at the top too, where a long review needs no scrolling, once the layouts are checked.
        #expect(sections.first?.label == "Problems" && sections.first?.parts == lines)
        #expect(RoomUpdateText.sections(review, layoutsChecked: false).first?.label == "Walls")
    }

    /// An item in a zone where the update puts a closet: the copy has it in no zone, as an item in a closet is.
    @Test func anItemANewClosetTakesInLeavesItsZone() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan())
        defer { fixture.remove() }
        var plan = try fixture.review().plan
        plan.before.closets = nil
        var layout = try fixture.store.layout(variant: "dressed")
        layout.zones = [Zone(id: "zone-1", purpose: .reading, focalPoint: .item(id: "dresser-9"))]
        layout.items[0].zoneID = "zone-1"
        #expect(throws: ValidationError.self) { try layout.validated(in: plan.room) }
        let outcome = try #require(
            RoomUpdateLayouts.check([("dressed", .success(layout))], taken: ["dressed"], plan: plan).first)
        guard case .saved(_, let copy, _) = outcome.fate else {
            Issue.record("not saved: \(outcome.fate)")
            return
        }
        #expect(copy.items[0].zoneID == nil && copy.zones[0].focalPoint == nil)
        #expect(throws: Never.self) { try copy.validated(in: plan.room) }
        #expect(
            outcome.changes == [
                "cleared dresser-9's zone, zone-1 (it stands in closet-1 now)",
                "cleared zone-1's focal point, dresser-9 (it stands in closet-1 now)",
            ], "\(outcome.changes)")
    }

    // MARK: Closets (decision 1324)

    @Test func aCarriedClosetsItemKeepsItsPose() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan())
        defer { fixture.remove() }
        let before = try fixture.store.layout(variant: "dressed")
        let review = try fixture.review()
        #expect(review.plan.closetsCarried == ["closet-1"])
        #expect(ClosetRegions.closetID(of: before.items[0], in: review.plan.room) == "closet-1")
        let outcome = try outcome(review.layouts, "dressed")
        #expect(outcome.fate == .kept && outcome.changes.isEmpty)
        _ = try RoomUpdater.apply(review, house: fixture.house)
        #expect(try fixture.store.layout(variant: "dressed") == before)
        #expect(try fixture.store.manifest().variants.map(\.name) == ["main", "dressed"])
        let report = RuleCatalog.standard.evaluate(prepared: try PreparedRoom(fixture.store.room()), layout: before)
        #expect(report.isValid)
    }

    @Test func aDroppedClosetsItemsFailInTheUpdatedLayout() throws {
        let fixture = try ClosetUpdateHouse.make(
            after: ClosetSamples.hallPlan(eastDoors: [], hasCloset: false))
        defer { fixture.remove() }
        // The same dresser in another layout is one item, not two.
        let store = try fixture.store
        try store.addVariant(named: "dressed-again", layout: try store.layout(variant: "dressed"))
        let review = try fixture.review()
        #expect(review.plan.closetsCarried.isEmpty)
        let closets = try #require(RoomUpdateText.sections(review).first { $0.label == "Closets" })
        #expect(
            closets.parts.count == 1 && closets.parts[0].hasSuffix("; 1 item stands in it"), "\(closets.parts)")
        for name in ["dressed", "dressed-again"] {
            let outcome = try outcome(review.layouts, name)
            #expect(outcome.failures.contains { $0.contains("dresser-9") }, "\(outcome.failures)")
            switch outcome.fate {
            case .saved(_, _, let repaired): #expect(repaired)
            case .rejected(let reason): #expect(!reason.isEmpty)
            case .kept, .willNotOpen, .alreadyInvalid, .alreadyUnreadable:
                Issue.record("not a failing layout: \(outcome.fate)")
            }
        }
        // The owner's layout stays as it was.
        let before = try store.layout(variant: "dressed")
        _ = try RoomUpdater.apply(review, house: fixture.house)
        #expect(store.rawLayouts().contains(before))
    }

    /// The owner takes out a closet gone from the plan with a dresser in it.
    @Test func aLayoutWithADresserInARemovedClosetIsRepairedBeside() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan(hasCloset: false))
        defer { fixture.remove() }
        // Left alone, the closet stays for its dresser.
        #expect(try fixture.review().plan.closets == [.leftThoughGone(closetID: "closet-1", canRemove: true)])
        let review = try fixture.review(choices: RoomUpdateChoices(closetRemovals: ["closet-1": true]))
        #expect(review.plan.closets == [.removed(closetID: "closet-1")])
        let outcome = try outcome(review.layouts, "dressed")
        switch outcome.fate {
        case .saved(let name, _, _): #expect(name == "dressed-updated")
        case .rejected(let reason): #expect(!reason.isEmpty)
        case .kept, .willNotOpen, .alreadyInvalid, .alreadyUnreadable:
            Issue.record("not a failing layout: \(outcome.fate)")
        }
        #expect(outcome.stoodIn == ["closet-1": ["dresser-9"]])
        let file = try fixture.store.url.appending(path: "designs/dressed.json")
        let before = try Data(contentsOf: file)
        _ = try RoomUpdater.apply(review, house: fixture.house)
        #expect(try fixture.store.room().closets == nil)
        #expect(try Data(contentsOf: file) == before)
    }

    /// Its closet removed, or made too shallow to hold it.
    @Test(arguments: [ClosetSamples.hallPlan(hasCloset: false), ClosetSamples.hallPlan(depth: 1.5)])
    func aLayoutsLineNamesTheCloset(after: SyntheticMagicPlanExport) throws {
        let fixture = try ClosetUpdateHouse.make(after: after, dressed: false)
        defer { fixture.remove() }
        let store = try fixture.store
        var closet = try #require(try store.room().closets?.first)
        closet.name = "Made-up Walk-in"
        try fixture.answer(.setCloset(closet))
        try store.save(layout: ClosetUpdateHouse.dressed(try store.room()), variant: "dressed")
        let review = try fixture.review(choices: RoomUpdateChoices(closetRemovals: ["closet-1": true]))
        let layouts = try #require(RoomUpdateText.sections(review).last)
        #expect(layouts.label == "Layouts")
        let line = try #require(layouts.parts.first { $0.hasPrefix("dressed: ") })
        #expect(line.hasSuffix("; dresser-9 stood in Made-up Walk-in"), "\(line)")
        #expect(layouts.parts.filter { $0.contains("stood in") }.count == 1)
    }

    /// The closet moved 6 cm off its wall, its dresser still inside.
    @Test func aLayoutInAMovedClosetKeepsItsPose() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan(gap: 0.18))
        defer { fixture.remove() }
        let before = try fixture.store.layout(variant: "dressed")
        let review = try fixture.review()
        #expect(review.plan.room.closets?.first?.outline != review.plan.before.closets?.first?.outline)
        #expect(try outcome(review.layouts, "dressed").fate == .kept)
        _ = try RoomUpdater.apply(review, house: fixture.house)
        #expect(try fixture.store.layout(variant: "dressed") == before)
    }
}
