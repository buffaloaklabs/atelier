import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// What changes in the headset may spend, and what Undo goes back to (decision 2108).
struct ChangeAllowanceTests {
    @Test func nothingIsSpentBeforeTheOwnerAnswers() {
        var allowance = ChangeAllowance()
        let reserved = allowance.reserve(30, for: UUID())
        #expect(!reserved)
        #expect(allowance.left == nil)
        let free = allowance.allow(0)
        #expect(free)
        let afterFree = allowance.reserve(30, for: UUID())
        #expect(!afterFree)
        #expect(allowance.left == 0)
    }

    @Test func onlyAnOfferedAmountIsAllowed() {
        var allowance = ChangeAllowance()
        for cents in [-100, 1, 299, 9_999] {
            let taken = allowance.allow(cents)
            #expect(!taken)
        }
        #expect(allowance.allowed == nil)
        _ = allowance.allow(100)
        _ = allowance.allow(300)
        #expect(allowance.left == 400)
    }

    @Test func twoAtOnceCannotBothTakeTheLast() {
        var allowance = ChangeAllowance()
        _ = allowance.allow(100)
        let ids = (0..<4).map { _ in UUID() }
        let taken = ids.map { allowance.reserve(30, for: $0) }
        #expect(taken == [true, true, true, false])
        #expect(allowance.left == 10)
        let again = allowance.reserve(5, for: ids[0])
        #expect(!again)
        // One failed for nothing: its price is free again.
        allowance.settle(ids[0], charged: 0)
        #expect(allowance.left == 40)
        // One charged, and one whose answer was lost, which counts.
        allowance.settle(ids[1], charged: 30)
        allowance.settle(ids[2], charged: nil)
        allowance.settle(ids[2], charged: nil)
        #expect(allowance.spent == 60)
        #expect(allowance.left == 40)
    }

    @Test func aChargeOverThePriceNeverLeavesLessThanNothing() {
        var allowance = ChangeAllowance()
        _ = allowance.allow(100)
        let id = UUID()
        _ = allowance.reserve(100, for: id)
        allowance.settle(id, charged: 140)
        #expect(allowance.left == 0)
    }

    @Test func aPriceIsWholeCentsRoundedUp() throws {
        func cents(_ amount: String, _ currency: String = "USD") throws -> Int? {
            ChangeAllowance.cents(Money(amount: try #require(Decimal(string: amount)), currency: currency))
        }
        #expect(try cents("0.30") == 30)
        #expect(try cents("0.301") == 31)
        #expect(try cents("0.30", "EUR") == nil)
        #expect(try cents("-1") == nil)
    }

    @Test func undoGoesBackOneAndNeverPastTheKeptPiece() {
        var trail = ChangeTrail<String>()
        #expect(!trail.canUndo)
        trail.show("B")
        trail.show("C")
        trail.replaceShown("C turned")
        #expect(trail.shown == "C turned")
        let steps = [trail.undo(), trail.undo(), trail.undo()]
        #expect(steps == [true, true, false])
        #expect(trail.shown == nil)
        trail.show("D")
        trail.show("E")
        let restored = trail.restore()
        #expect(restored)
        #expect(trail.shown == nil)
        trail.show("F")
        let kept = trail.keep()
        #expect(kept == "F")
        #expect(!trail.canUndo)
    }
}
