import Foundation
import Testing

@testable import AtelierCore

struct ColorContrastTests {
    @Test func blackOnWhiteIsTwentyOne() {
        #expect(abs(PlanTheme.Color(hex: 0x000000).contrast(with: PlanTheme.Color(hex: 0xFFFFFF)) - 21) < 0.01)
    }

    @Test func aColorOnItselfIsOne() {
        let color = PlanTheme.Color(hex: 0x3F5C7D)
        #expect(abs(color.contrast(with: color) - 1) < 1e-9)
    }

    @Test func alphaIsCompositedFirst() {
        let white = PlanTheme.Color(hex: 0xFFFFFF)
        let half = PlanTheme.Color(hex: 0x000000, alpha: 0.5)
        let composited = half.composited(over: white)
        #expect(abs(composited.red - 128) <= 1 && abs(composited.green - 128) <= 1 && abs(composited.blue - 128) <= 1)
        #expect(composited.alpha == 1)
        #expect(half.contrast(with: white) == composited.contrast(with: white))
    }

    @Test func theBoardsRatiosAreReproduced() {
        let floor = PlanTheme.Color(hex: 0xF2F6FB)
        #expect(abs(PlanTheme.Color(hex: 0x1B3554).contrast(with: floor) - 11.49) < 0.01)
        #expect(abs(PlanTheme.Color(hex: 0x8F5600).contrast(with: floor) - 5.53) < 0.01)
    }
}
