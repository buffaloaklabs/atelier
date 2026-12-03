#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// Compare All over `living-rect` of a fixture house: every layout of the room in one table of the rules, with
    /// pinned plans that draw the selected rule's zones.
    @MainActor
    struct CompareAllTests {
        private func openLivingRect() async throws -> StudioModel {
            let model = StudioModel(house: try fixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        @Test func everyLayoutIsAColumnAndEveryRuleARow() async throws {
            let model = try await openLivingRect()
            await model.enterCompareAll()
            #expect(model.mode == .compareAll)
            let table = try #require(model.comparison)
            // 29 now; the plan said 26 (decision 264).
            #expect(table.columns.count == fixtureCatalog.layouts(forRoom: "living-rect").count)
            #expect(Set(table.columns.map(\.id)) == Set(fixtureCatalog.layouts(forRoom: "living-rect")))
            #expect(table.rows.map(\.id) == RuleCatalog.standard.rules.map(\.id))
        }

        @Test func theActiveLayoutAndTheTwoBestArePinned() async throws {
            let model = try await openLivingRect()
            await model.enterCompareAll()
            let table = try #require(model.comparison)
            #expect(model.pinnedVariants.count == 3)
            #expect(model.pinnedVariants.first == "good")
            let best = table.columns.filter { $0.id != "good" && $0.isValid }.sorted { $0.plainScore > $1.plainScore }
                .prefix(2)
            #expect(Array(model.pinnedVariants.dropFirst()) == best.map(\.id))
        }

        @Test func pinningKeepsAtMostThree() async throws {
            let model = try await openLivingRect()
            await model.enterCompareAll()
            let unpinned = try #require(model.comparison?.columns.first { !model.pinnedVariants.contains($0.id) }).id
            model.togglePin(unpinned)
            #expect(model.pinnedVariants.count == 3)
            #expect(model.pinnedVariants.last == unpinned)
            model.togglePin(unpinned)
            #expect(model.pinnedVariants.count == 2)
            #expect(!model.pinnedVariants.contains(unpinned))
        }

        @Test func aSelectedRuleDrawsItsZonesOnEveryPinnedPlan() async throws {
            let model = try await openLivingRect()
            await model.enterCompareAll()
            model.pinnedVariants = ["good", "walkway-20-inches"]
            model.selectedRule = "passageConnectivity"
            let broken = try #require(model.pinnedScene(for: "walkway-20-inches"))
            #expect(broken.elements.contains { $0.style == .violation })
            #expect(try #require(model.pinnedScene(for: "good")).elements.allSatisfy { $0.style != .violation })
            // Drawn with every clearance, so a passing layout shows the selected rule's zones too.
            model.selectedRule = nil
            #expect(try #require(model.pinnedScene(for: "good")).elements.allSatisfy { $0.style != .clearance })
            model.selectedRule = "doorSwingClear"
            #expect(try #require(model.pinnedScene(for: "good")).elements.contains { $0.style == .clearance })
        }

        @Test func leavingReturnsToTheSameEditing() async throws {
            let model = try await openLivingRect()
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            #expect(model.session?.canUndo == true)
            await model.enterCompareAll()
            model.leaveCompareAll()
            #expect(model.mode == .edit)
            #expect(model.activeVariant == "good")
            #expect(model.session?.canUndo == true)
            #expect(model.session?.undoName == "Move armchair-1")
        }

        @Test func doubleClickingAColumnEditsIt() async throws {
            let model = try await openLivingRect()
            await model.enterCompareAll()
            model.edit("no-lamps")
            #expect(model.mode == .edit)
            #expect(model.activeVariant == "no-lamps")
        }

        @Test func theTableSortsByDifference() async throws {
            let model = try await openLivingRect()
            await model.enterCompareAll()
            #expect(model.displayedRows.map(\.id) == RuleCatalog.standard.rules.map(\.id))
            model.sortsByDifference = true
            #expect(model.displayedRows.map(\.id) == model.comparison?.sortedByDifference().rows.map(\.id))
        }
        @Test func cellsReadAsValueAndScore() async throws {
            let model = try await openLivingRect()
            await model.enterCompareAll()
            let table = try #require(model.comparison)
            func cell(_ rule: RuleID, _ variant: String) throws -> (ComparisonTable.Cell, Severity) {
                let row = try #require(table.rows.first { $0.id == rule })
                let column = try #require(table.columns.firstIndex { $0.id == variant })
                return (row.cells[column], row.severity)
            }
            let (walkway, hard) = try cell("passageConnectivity", "walkway-20-inches")
            let text = CompareText.cell(walkway, severity: hard)
            #expect(text.primary.contains("′"))
            #expect(text.secondary?.contains("ail") == true)
            let (passing, _) = try cell("passageConnectivity", "good")
            #expect(CompareText.cell(passing, severity: hard) == ("Pass", nil))
            let (lighting, soft) = try cell("lightingLayers", "no-lamps")
            let score = try #require(lighting.score.map(InspectorText.score))
            let lightingText = CompareText.cell(lighting, severity: soft)
            // The value over the score; with no measurement, the score alone leads.
            #expect(lighting.value == nil ? lightingText.primary == score : lightingText.secondary == score)
            let absent = ComparisonTable.Cell(status: .notApplicable, score: nil, value: nil, failureCount: 0)
            #expect(CompareText.cell(absent, severity: hard).primary == "–")
        }
    }
#endif
