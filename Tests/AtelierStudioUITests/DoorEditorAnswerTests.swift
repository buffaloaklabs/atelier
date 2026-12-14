#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Testing

    @testable import AtelierStudioUI

    /// The door editor's answer, a pair of doors (decision 860) and a passage (decision 862) included.
    struct DoorEditorAnswerTests {
        private func answer(
            style: DoorSwing.Style?, hand: DoorText.Hand? = nil, direction: DoorSwing.Direction? = nil,
            isPair: Bool = false, kind: Opening.Kind = .door
        ) -> RoomAnswer? {
            DoorEditor.answer(
                openingID: "door-1", kind: kind, style: style, hand: hand, direction: direction, isPair: isPair)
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
                answer(style: .hinged, hand: .left, direction: .outward, isPair: true, kind: .closetDoor)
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
                answer(style: .bifold, isPair: true, kind: .closetDoor)
                    == .door(openingID: "door-1", kind: .closetDoor, swing: DoorSwing(style: .bifold, leaves: .pair)))
            #expect(answer(style: nil, isPair: true) == nil)
        }

        @Test func aPassageNeedsNothingAndDropsAnySwingChosen() {
            #expect(answer(style: nil, kind: .passage) == .door(openingID: "door-1", kind: .passage, swing: nil))
            #expect(
                answer(style: .hinged, hand: .left, direction: .inward, isPair: true, kind: .passage)
                    == .door(openingID: "door-1", kind: .passage, swing: nil))
        }

        @Test func aWindowIsNoChoice() {
            #expect(answer(style: .sliding, kind: .window) == nil)
        }
    }
#endif
