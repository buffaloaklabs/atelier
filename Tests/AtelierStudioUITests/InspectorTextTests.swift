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
            let (attention, passing, _) = InspectorText.findings(try report("walkway-20-inches"), delta: nil)
            #expect(!attention.isEmpty)
            #expect(attention.allSatisfy { $0.change.after?.status == .fail })
            #expect(!passing.isEmpty)
            #expect(passing.allSatisfy { $0.change.after?.status != .fail })
        }

        /// A rule with several findings is named once, by its first row, with its other rows right under it
        /// (decision 296).
        @Test func eachRuleIsNamedOnce() throws {
            for variant in ["walkway-20-inches", "good", "everything-on-one-side"] {
                let (attention, passing, _) = InspectorText.findings(try report(variant), delta: nil)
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

        /// The owner's hand test: with an armchair across the door, "Everything reachable" is named once in the
        /// findings, its unreachable items in rows under it, after the edit as before (decisions 296 and 331).
        @Test func aBlockedDoorNamesEverythingReachableOnce() throws {
            let room = try fixtureCatalog.room("living-rect")
            let good = try fixtureCatalog.layout(room: "living-rect", variant: "good")
            var blocked = good
            let index = try #require(blocked.items.firstIndex { $0.id == "armchair-1" })
            blocked.items[index].position = Vec2(x: 3.8, z: 0.75)
            let before = RuleCatalog.standard.evaluate(room: room, layout: good)
            let after = RuleCatalog.standard.evaluate(room: room, layout: blocked)
            for delta in [nil, ReportDelta(before: before, after: after)] {
                let (attention, passing, _) = InspectorText.findings(after, delta: delta)
                let lines = attention + passing
                let reachable = lines.filter { $0.change.after?.ruleID.rawValue == "passageConnectivity" }
                #expect(reachable.count > 1)
                #expect(reachable.filter(\.namesRule).count == 1)
                #expect(reachable.first?.namesRule == true)
            }
        }

        @Test func aSizeIsWidthByDepthByHeight() {
            let sofa = ItemSize(width: 2.1336, depth: 0.9144, height: 0.8128)
            #expect(InspectorText.size(sofa) == "7′ 0″ × 3′ 0″ × 2′ 8″")
        }

        /// `chair-in-door-swing` with its door-swing failure ignored, and its report.
        private func ignoredSwing() throws -> (plain: RuleReport, ignored: RuleReport) {
            let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
            var layout = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
            let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
            let index = try #require(
                plain.findings.firstIndex { $0.ruleID == "doorSwingClear" && $0.status == .fail })
            let identity = try #require(plain.findingIdentities[index])
            layout.ignoredFindings = [
                try #require(IgnoredFinding(plain.findings[index], identity: identity, note: nil, at: Date()))
            ]
            return (plain, RuleCatalog.standard.evaluate(prepared: room, layout: layout))
        }

        @Test func ignoredFindingsAreTheirOwnPart() throws {
            let (plain, ignored) = try ignoredSwing()
            #expect(InspectorText.findings(plain, delta: nil).ignored.isEmpty)
            for delta in [nil, ReportDelta(before: plain, after: ignored)] {
                let parts = InspectorText.findings(ignored, delta: delta)
                #expect((parts.attention + parts.passing).allSatisfy { $0.change.after?.status != .ignored })
                #expect(parts.ignored.count == 1)
                #expect(parts.ignored.first?.change.after?.ruleID == "doorSwingClear")
            }
            // One that was ignored and is gone after an edit is in no part.
            var gone = ignored
            gone.findings.removeAll { $0.status == .ignored }
            let parts = InspectorText.findings(gone, delta: ReportDelta(before: ignored, after: gone))
            #expect(parts.ignored.isEmpty)
            #expect((parts.attention + parts.passing).allSatisfy { $0.change.before?.status != .ignored })
        }

        @MainActor
        @Test func theRingsLabelCountsIgnored() throws {
            let (plain, ignored) = try ignoredSwing()
            let label = ScoreRing.label(FindingCounts(report: ignored))
            #expect(label.contains(" passing") && label.hasSuffix(", 1 ignored"))
            #expect(!ScoreRing.label(FindingCounts(report: plain)).contains("ignored"))
            // The line's help says what the layout would be without the ignore.
            #expect(
                InspectorText.withoutIgnores(ignored)
                    == "Without them: \(InspectorText.score(plain.softScore)), invalid")
            #expect(InspectorText.withoutIgnores(plain) == nil)
        }
    }
#endif
