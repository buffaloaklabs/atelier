import Foundation
import Testing

@testable import AtelierCore
@testable import AtelierStudio

/// `PieceFit`: a piece put on an item of its kind, checked by the hard rules and, when it fails, by one capped repair
/// with the item held still (decision 311). The repair cases run real repairs in a debug build.
struct PieceFitTests {
    private func piece(_ id: String) throws -> Piece {
        try #require(try fixtureCatalog.pieces().pieces.first { $0.id == id })
    }

    private func check(
        _ pieceID: String, room: String = "living-rect", variant: String, preferring: String? = nil,
        layout change: ((inout Layout) -> Void)? = nil, options: PieceFitOptions = .standard
    ) throws -> PieceFitCell {
        var layout = try fixtureCatalog.layout(room: room, variant: variant)
        change?(&layout)
        return PieceFit.check(
            try piece(pieceID), in: layout, variant: variant, room: try PreparedRoom(fixtureCatalog.room(room)),
            profile: nil, preferring: preferring, options: options)
    }

    @Test func harborSofaFits() throws {
        let cell = try check("harbor-sofa", variant: "good")
        guard case .fits(let score) = cell.verdict else {
            Issue.record("\(cell.verdict)")
            return
        }
        #expect(cell.itemID == "sofa-1")
        #expect(cell.layout.item("sofa-1")?.pieceID == "harbor-sofa")
        #expect(score > 0 && score <= 1)
        #expect(PieceFitText.verdict(cell) == String(format: "Fits · %.2f", score))
    }

    @Test func grandSofaFitsAfterMovingTheSideTable() throws {
        let good = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let cell = try check("grand-sofa", variant: "good")
        guard case .fitsAfterMoving(let moved, _) = cell.verdict else {
            Issue.record("\(cell.verdict)")
            return
        }
        #expect(moved.contains("side-table-1") && !moved.contains("sofa-1"))
        let sofa = try #require(cell.layout.item("sofa-1"))
        #expect(sofa.position == good.item("sofa-1")?.position && !sofa.locked)
        #expect(cell.report.isValid)
        #expect(PieceFitText.verdict(cell).hasPrefix("Fits after moving side-table-1 · "))
    }

    @Test func ridersAreNotNamed() throws {
        let good = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let cell = try check("grand-sofa", variant: "good")
        guard case .fitsAfterMoving(let moved, _) = cell.verdict else {
            Issue.record("\(cell.verdict)")
            return
        }
        #expect(moved == ["side-table-1"])
        #expect(cell.layout.item("table-lamp-1")?.position != good.item("table-lamp-1")?.position)
    }

    @Test func longHaulSofaDoesNotFit() throws {
        let cell = try check("long-haul-sofa", variant: "good")
        guard case .doesNotFit(let finding) = cell.verdict else {
            Issue.record("\(cell.verdict)")
            return
        }
        #expect(finding.ruleID == "containment" && finding.itemIDs.contains("sofa-1"))
        #expect(PieceFitText.verdict(cell).hasPrefix("Does not fit: "))
    }

    @Test func anInvalidLayoutIsNotRepaired() throws {
        let stored = try fixtureCatalog.layout(room: "living-rect", variant: "walkway-20-inches")
        let cell = try check("harbor-sofa", variant: "walkway-20-inches")
        #expect(cell.verdict == .layoutAlreadyFails)
        #expect(cell.layout == stored)
        #expect(PieceFitText.verdict(cell) == "Layout already fails")
    }

    @Test func aFailureOfTheTargetAloneIsChecked() throws {
        let cell = try check("harbor-sofa", variant: "sofa-through-wall")
        #expect(cell.verdict != .layoutAlreadyFails)
    }

    @Test func aLayoutWithoutTheKindHasNoItem() throws {
        let cell = try check("paper-shade-lamp", variant: "good") { layout in
            layout.items.removeAll { $0.kind == .tableLamp }
        }
        #expect(cell.verdict == .noItem(.tableLamp) && cell.itemID == nil)
        #expect(PieceFitText.verdict(cell) == "No table lamp in this layout")
    }

    @Test func aLockedItemIsNotChecked() throws {
        let cell = try check("harbor-sofa", variant: "good") { layout in
            layout.items[layout.items.firstIndex { $0.id == "sofa-1" }!].locked = true
        }
        #expect(cell.verdict == .itemLocked("sofa-1"))
        #expect(PieceFitText.verdict(cell) == "sofa-1 is locked")
    }

    /// Two thin surface items resting on each other, one locked: a cycle of supports (decision 517).
    private func addTrayCycle(to layout: inout Layout) {
        let tray = { (id: String, elevation: Double, locked: Bool) in
            PlacedItem(
                id: id, kind: .other, name: id, size: ItemSize(width: 0.3, depth: 0.3, height: 0.02),
                position: Vec2(x: 1.8, z: 3.2), yawDegrees: 0, elevation: elevation, mount: .surface, locked: locked,
                placedBy: .user)
        }
        layout.items += [tray("tray-a", 0.5, true), tray("tray-b", 0.52, false)]
    }

    @Test func aCycleOfSupportsDoesNotHangTheLockCheck() throws {
        let cell = try check("harbor-sofa", variant: "good") { addTrayCycle(to: &$0) }
        #expect(cell.verdict != .itemLocked("sofa-1"))
    }

    @Test func aCycleOfSupportsDoesNotHangTheMovedItems() throws {
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        addTrayCycle(to: &layout)
        let tolerance = try PreparedRoom(fixtureCatalog.room("living-rect")).constants.restingTolerance
        #expect(Resting.supports(of: layout.items, tolerance: tolerance)["tray-a"] == "tray-b")
        #expect(PieceFit.movedItems([], in: layout, tolerance: tolerance).isEmpty)
    }

    @Test func theSelectedItemIsPreferred() throws {
        #expect(
            try check("reading-lounge-chair", variant: "good", preferring: "reading-chair-1").itemID
                == "reading-chair-1")
        #expect(try check("reading-lounge-chair", variant: "good", preferring: nil).itemID == "armchair-1")
        #expect(try check("reading-lounge-chair", variant: "good", preferring: "sofa-1").itemID == "armchair-1")
    }

    @Test func theCapBoundsTheRepair() throws {
        let cell = try check(
            "grand-sofa", variant: "good", options: PieceFitOptions(evaluationCap: 1, batchSize: 2))
        guard case .notCheckedFully = cell.verdict else {
            Issue.record("\(cell.verdict)")
            return
        }
        #expect(PieceFitText.verdict(cell).hasPrefix("Not checked fully: "))
    }

    /// A piece that cannot be put on the item for a reason other than a lock says so, not "is locked" (the
    /// review's M4).
    @Test func aPieceThatWouldNotValidateCannotBePlaced() throws {
        var piece = try piece("harbor-sofa")
        piece.size.width = 0
        let cell = PieceFit.check(
            piece, in: try fixtureCatalog.layout(room: "living-rect", variant: "good"), variant: "good",
            room: try PreparedRoom(fixtureCatalog.room("living-rect")), profile: nil, preferring: nil)
        guard case .cannotPlace(let reason) = cell.verdict else {
            Issue.record("\(cell.verdict)")
            return
        }
        #expect(reason.contains("size/width"))
        #expect(PieceFitText.verdict(cell) == "Cannot be placed")
    }
}
