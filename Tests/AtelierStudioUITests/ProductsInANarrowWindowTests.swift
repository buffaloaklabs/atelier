#if os(macOS)
    import Testing

    @testable import AtelierStudioUI

    /// The plan beside Products only where it can be read (decision 2125).
    @MainActor
    struct ProductsInANarrowWindowTests {
        @Test func theSmallestWindowShowsProductsAlone() {
            #expect(!CanvasArea.fitsPlanBesideProducts(StudioWindow.centerMinimumWidth))
        }

        @Test func aWiderOneShowsThePlanToo() {
            let least = ProductsView.width.minimum + 1 + CanvasArea.narrowestPlan
            #expect(CanvasArea.fitsPlanBesideProducts(least))
            #expect(!CanvasArea.fitsPlanBesideProducts(least - 1))
        }

        /// With no plan on screen no command steps through its items, and it takes the keys back once Products closes.
        @Test func aHiddenPlanTakesNoKeysAndGetsThemBack() async throws {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.planHidden(false)
            #expect(model.canStepItems && model.canvasFocusCount == 0)
            model.planHidden(true)
            #expect(!model.canStepItems && model.selectAdjacentItem(1) == nil)
            model.planHidden(false)
            #expect(model.canStepItems && model.canvasFocusCount == 1)
        }

        /// Before the first layout the width is not known, and the plan is not taken away.
        @Test func anUnknownWidthKeepsThePlan() {
            #expect(CanvasArea.fitsPlanBesideProducts(0))
        }
    }
#endif
