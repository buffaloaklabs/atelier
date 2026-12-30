import Testing

@testable import AtelierVisionKit

struct CardSizeTests {
    @Test func aCardKeepsItsSizeToTheEyeAndDoesNotSway() {
        #expect(CardSize.scale(distance: 0.4, now: 1) == 1)
        #expect(CardSize.scale(distance: 2.7, now: 1) == 2.7 / CardSize.near)
        #expect(CardSize.scale(distance: 2.8, now: 3) == 3)
        #expect(CardSize.scale(distance: 40, now: 3) == CardSize.largest)
    }
}
