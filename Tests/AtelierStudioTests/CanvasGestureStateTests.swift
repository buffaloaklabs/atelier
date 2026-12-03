import Foundation
import Testing

@testable import AtelierStudio

struct CanvasGestureStateTests {
    /// The events a gesture receives, in order, and what each returned: an `Action` for a move, whether it did
    /// anything for an Escape or an end. (`#expect` cannot call a mutating method itself.)
    private enum Event {
        case move(Int)
        case escape
        case end
    }

    private enum Result: Equatable {
        case action(CanvasGestureState<Int>.Action)
        case did(Bool)
    }

    private func run(_ events: [Event], on state: inout CanvasGestureState<Int>) -> [Result] {
        events.map { event in
            switch event {
            case .move(let gesture): .action(state.changed(gesture))
            case .escape: .did(state.cancel())
            case .end: .did(state.ended())
            }
        }
    }

    @Test func aGestureBeginsOnItsFirstMoveAndMovesAfter() {
        var state = CanvasGestureState<Int>()
        #expect(state.phase == .idle)
        #expect(run([.move(1), .move(1)], on: &state) == [.action(.begin), .action(.move)])
        #expect(state.phase == .dragging(1))
        #expect(run([.end], on: &state) == [.did(true)])
        #expect(state.phase == .idle)
    }

    /// Escape mid-drag: every later move and the end of that gesture are ignored (decision 266).
    @Test func aCanceledGestureIgnoresTheRestOfItsEvents() {
        var state = CanvasGestureState<Int>()
        #expect(run([.move(1), .move(1), .escape], on: &state) == [.action(.begin), .action(.move), .did(true)])
        #expect(state.phase == .canceled(1))
        #expect(run([.move(1), .move(1), .end], on: &state) == [.action(.ignore), .action(.ignore), .did(false)])
        #expect(state.phase == .idle)
    }

    @Test func aNewGestureBeginsAfterACanceledOne() {
        var state = CanvasGestureState<Int>()
        let results = run([.move(1), .escape, .end, .move(2), .move(2)], on: &state)
        #expect(results == [.action(.begin), .did(true), .did(false), .action(.begin), .action(.move)])
    }

    /// A gesture whose end never arrived (the system took it) does not swallow the next one.
    @Test func aGestureWithAnotherIdentityBeginsAfresh() {
        var state = CanvasGestureState<Int>()
        #expect(run([.move(1), .escape, .move(2)], on: &state) == [.action(.begin), .did(true), .action(.begin)])
        #expect(state.phase == .dragging(2))
    }

    @Test func escapeWithNoGestureCancelsNothing() {
        var state = CanvasGestureState<Int>()
        #expect(run([.escape, .end], on: &state) == [.did(false), .did(false)])
        #expect(state.phase == .idle)
        #expect(run([.move(1), .escape, .escape], on: &state) == [.action(.begin), .did(true), .did(false)])
    }
}
