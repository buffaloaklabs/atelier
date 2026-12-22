#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import CoreGraphics
    import Testing

    @testable import AtelierStudioUI

    /// The canvas's "ignored" tag over a selected item (decision 1414).
    @MainActor
    struct IgnoredCanvasTagTests {
        @Test func theTagShowsOnlyForASelectedItem() async throws {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            model.selectVariant("chair-in-door-swing")
            await model.waitForVariants()
            let identities = try #require(model.session?.report.findingIdentities)
            let swing = try #require(identities.compactMap(\.self).first { $0.ruleID == "doorSwingClear" })
            model.selectedItemID = "armchair-1"
            #expect(model.ignoredTagItemIDs.isEmpty)
            await model.ignoreFinding(swing, note: "")
            model.selectedItemID = nil
            #expect(model.ignoredTagItemIDs.isEmpty)
            model.selectedItemID = "armchair-1"
            #expect(model.ignoredTagItemIDs == ["armchair-1"])

            // None while the chair is dragged.
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: start + Vec2(x: 0.01, z: 0))
            #expect(model.ignoredTagItemIDs.isEmpty)
            model.cancelDrag()
            #expect(model.ignoredTagItemIDs == ["armchair-1"])

            model.selectedItemID = "sofa-1"
            #expect(model.ignoredTagItemIDs.isEmpty)
            model.selectedItemID = "armchair-1"
            await model.restoreFinding(swing)
            #expect(model.ignoredTagItemIDs.isEmpty)
        }

        @Test func theTagSitsOverTheItemAndInsideTheCanvas() {
            let box = [
                CGPoint(x: 100, y: 80), CGPoint(x: 140, y: 80), CGPoint(x: 140, y: 120), CGPoint(x: 100, y: 120),
            ]
            #expect(IgnoredTags.anchor(box) == CGPoint(x: 120, y: 64))
            let high = box.map { CGPoint(x: $0.x, y: $0.y - 75) }
            #expect(IgnoredTags.anchor(high) == CGPoint(x: 120, y: 21))
            #expect(IgnoredTags.anchor([]) == nil)
        }
    }
#endif
