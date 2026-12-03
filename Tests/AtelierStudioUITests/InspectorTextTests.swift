#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    struct InspectorTextTests {
        private func report(_ variant: String) throws -> RuleReport {
            let room = try fixtureCatalog.room("living-rect")
            let layout = try fixtureCatalog.layout(room: "living-rect", variant: variant)
            return RuleCatalog.standard.evaluate(room: room, layout: layout)
        }

        @Test func theScoreHasTwoDecimalsAndShowsItsChange() throws {
            var before = try report("good")
            before.softScore = 0.81
            var after = before
            after.softScore = 0.7712
            #expect(InspectorText.score(nil, current: before) == "0.81")
            let delta = ReportDelta(before: before, after: after)
            #expect(InspectorText.score(delta, current: after) == "0.81 → 0.77")
        }

        @Test func theBannerNamesTheFirstHardFailureInFeetAndInches() throws {
            #expect(InspectorText.invalidBanner(try report("good")) == nil)
            let banner = try #require(InspectorText.invalidBanner(try report("walkway-20-inches")))
            #expect(banner.hasPrefix("Invalid: passageConnectivity"))
            #expect(banner.contains("′"))
        }

        @Test func aSizeIsWidthByDepthByHeight() {
            let sofa = ItemSize(width: 2.1336, depth: 0.9144, height: 0.8128)
            #expect(InspectorText.size(sofa) == "7′ 0″ × 3′ 0″ × 2′ 8″")
        }
    }
#endif
