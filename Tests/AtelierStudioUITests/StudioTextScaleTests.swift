#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// The canvas's plans keep their text at about one size on screen, whatever the pane's fitted scale (decision 420).
    @MainActor
    struct StudioTextScaleTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openLivingRect() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        /// The on-screen sizes, in points, of the text the canvas draws at `viewportScale`: every text but the scale
        /// bar's and the axis marker's, which a fitted canvas leaves out (`PlanPainter.cornerStyles`).
        private func onScreenSizes(_ scene: PlanScene, viewportScale: Double) -> [Double] {
            scene.elements.compactMap { element -> Double? in
                guard !PlanPainter.cornerStyles.contains(element.style) else { return nil }
                switch element.shape {
                case .text(_, _, _, let fontSize, _), .verticalText(_, _, _, let fontSize, _):
                    return fontSize * viewportScale
                default: return nil
                }
            }
        }

        /// Every label, wall dimension and tag between 8.5 and 11.5 points, the largest at 11: the band the builder's
        /// smaller sizes leave below the target.
        private func expectInBand(_ sizes: [Double], _ context: String) {
            #expect(!sizes.isEmpty, "\(context): no text")
            for size in sizes {
                #expect(size >= 8.5 && size <= 11.5, "\(context): \(size) pt")
            }
            #expect(abs((sizes.max() ?? 0) - PlanTextScale.targetPoints) < 0.01, "\(context): \(sizes.max() ?? 0) pt")
        }

        @Test func aLabelKeepsItsSizeOnScreenAcrossTwoScales() async throws {
            let model = try await openLivingRect()
            let unscaled = try #require(model.displayedScene)
            // Before the canvas is measured, a small room in a large pane drew its labels at about twice their size.
            #expect((onScreenSizes(unscaled, viewportScale: 2.4).max() ?? 0) > 20)

            model.canvasFitted(viewportScale: 2.4)
            await model.waitForCanvasTextScale()
            let large = try #require(model.displayedScene)
            expectInBand(onScreenSizes(large, viewportScale: 2.4), "at 2.4")
            #expect(large.unplacedLabels.isEmpty)

            model.canvasFitted(viewportScale: 0.9)
            await model.waitForCanvasTextScale()
            let small = try #require(model.displayedScene)
            expectInBand(onScreenSizes(small, viewportScale: 0.9), "at 0.9")
            #expect(small.unplacedLabels.isEmpty)

            // The reference pane draws at the same text scale.
            model.referenceVariant = "no-lamps"
            let reference = try #require(model.planScene(for: "no-lamps"))
            expectInBand(onScreenSizes(reference, viewportScale: 0.9), "the reference at 0.9")
        }

        @Test func aRoomTooSmallForItsLabelsTakesSmallerText() async throws {
            let model = try await openLivingRect()
            // At 0.4 the room is drawn about 2 m to the inch: at 11 pt its labels do not all fit.
            model.canvasFitted(viewportScale: 0.4)
            await model.waitForCanvasTextScale()
            let scene = try #require(model.displayedScene)
            let sizes = onScreenSizes(scene, viewportScale: 0.4)
            let largest = sizes.max() ?? 0
            #expect(largest < PlanTextScale.targetPoints - 0.01)
            #expect(largest >= PlanTextScale.floorPoints - 0.01)
        }

        @Test func aSmallResizeKeepsTheScenes() async throws {
            let model = try await openLivingRect()
            model.canvasFitted(viewportScale: 2)
            await model.waitForCanvasTextScale()
            let before = model.canvasTextScale.current
            model.canvasFitted(viewportScale: 2.1)
            #expect(model.canvasTextScaleTask == nil)
            await model.waitForCanvasTextScale()
            #expect(model.canvasTextScale.current == before)
        }

        @Test func aResizeIsTakenOnceItSettles() async throws {
            let model = try await openLivingRect()
            model.canvasFitted(viewportScale: 2)
            await model.waitForCanvasTextScale()
            let first = model.canvasTextScale.current
            // Three sizes in quick succession: only the last is taken, after the debounce.
            model.canvasFitted(viewportScale: 1.5)
            model.canvasFitted(viewportScale: 1.2)
            model.canvasFitted(viewportScale: 1)
            #expect(model.canvasTextScale.current == first)
            await model.waitForCanvasTextScale()
            #expect(model.canvasTextScale.current == PlanTextScale.textScale(viewportScale: 1))
        }

        @Test func aDragHoldsTheTextScaleUntilItEnds() async throws {
            let model = try await openLivingRect()
            model.canvasFitted(viewportScale: 2)
            await model.waitForCanvasTextScale()
            let first = model.canvasTextScale.current
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: start + Vec2(x: 0.05, z: 0))
            model.canvasFitted(viewportScale: 1)
            #expect(model.canvasTextScaleTask == nil)
            #expect(model.canvasTextScale.current == first)
            await model.endDrag()
            await model.waitForCanvasTextScale()
            #expect(model.canvasTextScale.current == PlanTextScale.textScale(viewportScale: 1))
        }
    }
#endif
