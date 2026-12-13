#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Testing

    @testable import AtelierStudioUI

    /// The door editor's answer, a pair of doors included (decision 860).
    struct DoorEditorAnswerTests {
        private func answer(
            style: DoorSwing.Style?, hand: DoorText.Hand? = nil, direction: DoorSwing.Direction? = nil,
            isPair: Bool = false, isCloset: Bool = false
        ) -> RoomAnswer? {
            DoorEditor.answer(
                openingID: "door-1", isCloset: isCloset, style: style, hand: hand, direction: direction,
                isPair: isPair)
        }

        @Test func aHingedPairNeedsOnlyItsDirection() {
            #expect(answer(style: .hinged, isPair: true) == nil)
            #expect(
                answer(style: .hinged, direction: .inward, isPair: true)
                    == .door(
                        openingID: "door-1", kind: .door,
                        swing: DoorSwing(style: .hinged, direction: .inward, leaves: .pair)))
            // A hand chosen before Pair of doors was turned on is left out of the answer.
            #expect(
                answer(style: .hinged, hand: .left, direction: .outward, isPair: true, isCloset: true)
                    == .door(
                        openingID: "door-1", kind: .closetDoor,
                        swing: DoorSwing(style: .hinged, direction: .outward, leaves: .pair)))
        }

        @Test func aSingleHingedDoorStillNeedsItsHand() {
            #expect(answer(style: .hinged, direction: .inward) == nil)
            #expect(
                answer(style: .hinged, hand: .right, direction: .inward)
                    == .door(
                        openingID: "door-1", kind: .door,
                        swing: DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward)))
        }

        @Test func otherPairsNeedNothingMore() {
            #expect(
                answer(style: .bifold, isPair: true, isCloset: true)
                    == .door(openingID: "door-1", kind: .closetDoor, swing: DoorSwing(style: .bifold, leaves: .pair)))
            #expect(answer(style: nil, isPair: true) == nil)
        }
    }
#endif
