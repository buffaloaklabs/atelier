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
            // The first choice and the settled one; the two sizes passed through were never adopted.
            #expect(model.canvasTextScaleAdoptions == 2)
        }

        @Test func theFirstChoiceIsMadeDuringADragAndRedrawsIt() async throws {
            // A drag begun before the canvas is measured, as `--drag` does, still gets its text scale.
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: start + Vec2(x: 0.05, z: 0))
            await model.waitForLiveCheck(generation: 1)
            #expect(model.dragScene?.textScale == 1)
            model.canvasFitted(viewportScale: 2.4)
            await model.waitForCanvasTextScale()
            let chosen = try #require(PlanTextScale.textScale(viewportScale: 2.4))
            #expect(model.canvasTextScale.current == chosen)
            #expect(model.isDragging)
            #expect(model.displayedScene?.textScale == chosen)
            await model.endDrag()
        }

        /// `--drag` with `--window-size`: the first choice is made during the launch's drag at the window's default
        /// size, and the resize then waits for the drag to end. A screenshot's wait chooses it during the drag at once,
        /// rather than stalling to its limit and drawing the old scale (the text-size review's N1; decision 474).
        @Test func aScreenshotsWaitChoosesAResizeDuringTheLaunchsDrag() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: start + Vec2(x: 0.05, z: 0))
            await model.waitForLiveCheck(generation: 1)
            model.canvasFitted(viewportScale: 1)
            await model.waitForCanvasTextScale()
            #expect(model.canvasTextScale.fittedScale == 1)
            model.canvasFitted(viewportScale: 2.4)
            #expect(model.canvasTextScaleTask == nil)
            let clock = ContinuousClock()
            let started = clock.now
            let problem = await model.waitForFirstCanvasTextScale(limit: .seconds(10))
            #expect(problem == nil)
            #expect(clock.now - started < .seconds(5))
            let chosen = try #require(PlanTextScale.textScale(viewportScale: 2.4))
            #expect(model.canvasTextScale.current == chosen)
            #expect(model.isDragging)
            #expect(model.displayedScene?.textScale == chosen)
            await model.endDrag()
        }

        /// A wait that cannot be met says so when its limit passes, rather than returning silently (decision 474).
        @Test func aScreenshotsWaitSaysWhenItsLimitPasses() async throws {
            let model = try await openLivingRect()
            // The canvas never reports a size, so no scale is ever chosen.
            let problem = await model.waitForFirstCanvasTextScale(limit: .milliseconds(200))
            #expect(problem?.contains("was not chosen") == true)
        }

        /// Choices that keep arriving, a fitted scale moving back and forth, do not hold a screenshot's wait past its
        /// limit; it says why it gave up (the follow-ups review's M2; decision 476).
        @Test func aScreenshotsWaitKeepsItsLimitWhileChoicesKeepArriving() async throws {
            let model = try await openLivingRect()
            model.canvasFitted(viewportScale: 1)
            await model.waitForCanvasTextScale()
            // Both far from the scale chosen, and sooner apart than the debounce, so a choice is always waiting.
            let flicker = Task { @MainActor in
                var scale = 2.4
                while !Task.isCancelled {
                    model.canvasFitted(viewportScale: scale)
                    scale = scale == 2.4 ? 1.6 : 2.4
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
            defer { flicker.cancel() }
            model.canvasFitted(viewportScale: 1.6)
            let clock = ContinuousClock()
            let started = clock.now
            let problem = await model.waitForFirstCanvasTextScale(limit: .milliseconds(500))
            #expect(clock.now - started < .seconds(5))
            #expect(problem?.contains("was not chosen") == true, "\(String(describing: problem))")
        }

        @Test func anotherRoomGetsItsOwnChoice() async throws {
            let model = StudioModel(house: try fixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.canvasFitted(viewportScale: 2)
            await model.waitForCanvasTextScale()
            #expect(model.canvasTextScaleAdoptions == 1)
            // `office-small` has a `good` layout too: the same variant name at the same scale is still another plan.
            model.selectRoom("office-small")
            await model.waitForVariants()
            #expect(model.activeVariant == "good")
            model.canvasFitted(viewportScale: 2)
            await model.waitForCanvasTextScale()
            #expect(model.canvasTextScaleAdoptions == 2)
            #expect(model.canvasTextScaleKeys.first == "office-small")
        }

        @Test func aChoiceForOneRoomIsNotAdoptedInAnother() async throws {
            let model = StudioModel(house: try fixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            // The room changes after the choice for `living-rect` is computed and before it is adopted.
            model.beforeAdoptingCanvasTextScale = { [model] in
                model.beforeAdoptingCanvasTextScale = nil
                model.selectRoom("office-small")
            }
            model.canvasFitted(viewportScale: 2)
            await model.waitForCanvasTextScale()
            #expect(model.canvasTextScaleAdoptions == 0)
            #expect(model.canvasTextScale.fittedScale == nil)
            #expect(model.canvasTextScale.current == 1)
        }

        @Test func anOutdatedChoiceIsThrownAway() async throws {
            let model = try await openLivingRect()
            // A new size arrives while the first choice is computed: only the newer one is adopted.
            model.beforeAdoptingCanvasTextScale = { [model] in
                model.beforeAdoptingCanvasTextScale = nil
                model.canvasFitted(viewportScale: 1)
            }
            model.canvasFitted(viewportScale: 2.4)
            await model.waitForCanvasTextScale()
            #expect(model.canvasTextScaleAdoptions == 1)
            #expect(model.canvasTextScale.fittedScale == 1)
            #expect(model.canvasTextScale.current == PlanTextScale.textScale(viewportScale: 1))
        }

        @Test func theFittedScaleIsMeasuredOverTheRegionAtATextScaleOfOne() async throws {
            // The scale the canvas reports does not depend on the text scale chosen, so a choice cannot feed back.
            let model = try await openLivingRect()
            model.referenceVariant = "no-lamps"
            let atOne = try #require(model.canvasRegion)
            model.canvasFitted(viewportScale: 2.4)
            await model.waitForCanvasTextScale()
            #expect(model.canvasTextScale.current != 1)
            #expect(model.baseCanvasRegion == atOne)
            #expect(model.canvasRegion != atOne)
        }

        /// After a commit, the base region is measured off the main actor: the canvas reads the region last measured
        /// at once, and the new one when it lands, once per layout (the text-size review's M2; decision 475).
        @Test func theBaseRegionIsMeasuredOffTheMainActorAfterACommit() async throws {
            let model = try await openLivingRect()
            let atOne = try #require(model.canvasRegion)
            model.canvasFitted(viewportScale: 2.4)
            await model.waitForCanvasTextScale()
            #expect(model.canvasTextScale.current != 1)
            #expect(model.baseCanvasRegion == atOne)
            let version = model.baseCanvasRegionVersion
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            #expect(model.baseCanvasRegion == atOne)
            await model.waitForBaseCanvasRegion()
            #expect(model.baseCanvasRegionVersion == version + 1)
            let measured = try #require(model.baseCanvasRegion)
            #expect(model.baseCanvasRegionVersion == version + 1)
            // The same region a text scale of 1 measures for the edited layout.
            let again = try await openLivingRect()
            await again.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            #expect(again.canvasRegion == measured)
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
