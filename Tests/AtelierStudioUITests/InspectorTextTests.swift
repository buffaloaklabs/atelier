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
            #expect(banner.hasPrefix("Invalid: Everything reachable, "))
            #expect(banner.contains("′"))
            #expect(banner.contains("needs"))
        }

        @Test func everyRuleHasANameForPeople() {
            for rule in RuleCatalog.standard.rules {
                let name = InspectorText.ruleName(rule.id)
                #expect(!name.isEmpty && name != rule.id.rawValue && name.first?.isUppercase == true, "\(rule.id)")
            }
        }

        @Test func aShortfallBelowZeroReadsAsShort() throws {
            let room = try fixtureCatalog.room("living-rect")
            let layout = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
            let rug = try #require(report.findings.first { $0.ruleID.rawValue == "rugSizing" && $0.status == .fail })
            let text = try #require(InspectorText.measured(rug))
            #expect(!text.contains("−"))
            #expect(!text.contains("needs 0′ 0″"))
            let swing = try #require(report.findings.first { $0.ruleID.rawValue == "doorSwingClear" })
            #expect(InspectorText.measured(swing) == "reach into the swing 0′ 5½″")
        }

        @Test func passingFindingsFoldIntoACount() throws {
            let (attention, passing) = InspectorText.findings(try report("walkway-20-inches"), delta: nil)
            #expect(!attention.isEmpty)
            #expect(attention.allSatisfy { $0.change.after?.status == .fail })
            #expect(!passing.isEmpty)
            #expect(passing.allSatisfy { $0.change.after?.status != .fail })
        }

        /// A rule with several findings is named once, by its first row, with its other rows right under it
        /// (decision 296).
        @Test func eachRuleIsNamedOnce() throws {
            for variant in ["walkway-20-inches", "good", "everything-on-one-side"] {
                let (attention, passing) = InspectorText.findings(try report(variant), delta: nil)
                for lines in [attention, passing] {
                    let rules = lines.map { $0.change.after?.ruleID }
                    let named = lines.filter(\.namesRule).map { $0.change.after?.ruleID }
                    #expect(named.count == Set(rules.map { $0?.rawValue }).count, "\(variant)")
                    // A rule's rows are side by side, its first naming it.
                    for (index, line) in lines.enumerated() {
                        let previous = index > 0 ? lines[index - 1].change.after?.ruleID : nil
                        #expect(line.namesRule == (previous != line.change.after?.ruleID), "\(variant) \(index)")
                    }
                }
            }
            let passing = InspectorText.findings(try report("good"), delta: nil).passing
            #expect(passing.count > passing.filter(\.namesRule).count)
        }

        @Test func aSizeIsWidthByDepthByHeight() {
            let sofa = ItemSize(width: 2.1336, depth: 0.9144, height: 0.8128)
            #expect(InspectorText.size(sofa) == "7′ 0″ × 3′ 0″ × 2′ 8″")
        }
    }
#endif
