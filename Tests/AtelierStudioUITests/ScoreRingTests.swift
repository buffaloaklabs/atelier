#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    /// The score ring's drawing and its accessibility label (decision 412).
    @MainActor
    struct ScoreRingTests {
        /// The color at a point of a ring rendered at 2 pixels a point.
        private func color(_ image: CGImage, at point: CGPoint) throws -> PlanTheme.Color {
            let width = image.width
            let height = image.height
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            bytes.withUnsafeMutableBytes { buffer in
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            let offset = (Int(point.y * 2) * width + Int(point.x * 2)) * 4
            return PlanTheme.Color(
                hex: (Int(bytes[offset]) << 16) | (Int(bytes[offset + 1]) << 8) | Int(bytes[offset + 2]))
        }

        private func distance(_ a: PlanTheme.Color, _ b: PlanTheme.Color) -> Int {
            abs(a.red - b.red) + abs(a.green - b.green) + abs(a.blue - b.blue)
        }

        /// The point on the ring's center line at `degrees` clockwise from 12 o'clock.
        private func point(degrees: Double) -> CGPoint {
            let radians = degrees * .pi / 180
            return CGPoint(x: 28 + 25 * sin(radians), y: 28 - 25 * cos(radians))
        }

        @Test func theRingDrawsItsSegmentsColors() throws {
            let ring = ScoreRing(counts: FindingCounts(passing: 64, soft: 1, hard: 1), diameter: 56, lineWidth: 6)
                .background(Color.white)
                .environment(
                    \.studioColors,
                    StudioColors.resolve(
                        colorScheme: .light,
                        appearance: StudioAppearance(
                            increasedContrast: false, reduceTransparency: false)))
            let renderer = ImageRenderer(content: ring)
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            let palette = StudioPalette.palette(dark: false, increasedContrast: false)
            #expect(distance(try color(image, at: point(degrees: 45)), palette.ringPass) <= 6)
            #expect(distance(try color(image, at: point(degrees: -10)), palette.ringHard) <= 6)
        }

        @Test func theRingIsOneAccessibilityElement() {
            #expect(
                ScoreRing.label(FindingCounts(passing: 64, soft: 1, hard: 1))
                    == "64 passing, 1 soft warning, 1 hard failure")
            #expect(ScoreRing.label(FindingCounts(passing: 3, soft: 0, hard: 2)) == "3 passing, 2 hard failures")
            #expect(ScoreRing.label(FindingCounts(passing: 0, soft: 0, hard: 0)) == "No findings")
        }
    }
#endif
