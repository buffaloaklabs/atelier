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
        /// `living-rect`'s table, built once for the tests that need not build their own, since every build evaluates
        /// all of the room's layouts in full.
        nonisolated static let shared: (table: ComparisonTable, layouts: [String: Layout])? = {
            guard let room = try? PreparedRoom(try fixtureCatalog.room("living-rect")) else { return nil }
            var layouts: [String: Layout] = [:]
            let inputs = fixtureCatalog.layouts(forRoom: "living-rect").compactMap { name -> ComparisonInput? in
                guard let layout = try? fixtureCatalog.layout(room: "living-rect", variant: name) else { return nil }
                layouts[name] = layout
                return ComparisonInput(variant: name, layout: layout, profile: nil)
            }
            return (Comparison.build(room: room, inputs: inputs), layouts)
        }()

        /// `living-rect` in Compare All with the shared table.
        private func compareLivingRect() async throws -> StudioModel {
            let model = try await openLivingRect()
            guard let prebuilt = CompareAllTests.shared else { throw SharedTableNotBuilt() }
            await model.enterCompareAll(prebuilt: prebuilt)
            return model
        }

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
            // 30 now; the plan said 26 (decisions 264 and 275).
            #expect(table.columns.count == fixtureCatalog.layouts(forRoom: "living-rect").count)
            #expect(Set(table.columns.map(\.id)) == Set(fixtureCatalog.layouts(forRoom: "living-rect")))
            #expect(table.rows.map(\.id) == RuleCatalog.standard.rules.map(\.id))
        }

        @Test func theActiveLayoutAndTheTwoBestArePinned() async throws {
            let model = try await compareLivingRect()
            let table = try #require(model.comparison)
            #expect(model.pinnedVariants.count == 3)
            #expect(model.pinnedVariants.first == "good")
            let best = table.columns.filter { $0.id != "good" && $0.isValid }.sorted { $0.plainScore > $1.plainScore }
                .prefix(2)
            #expect(Array(model.pinnedVariants.dropFirst()) == best.map(\.id))
        }

        @Test func pinningKeepsAtMostThree() async throws {
            let model = try await compareLivingRect()
            let unpinned = try #require(model.comparison?.columns.first { !model.pinnedVariants.contains($0.id) }).id
            model.togglePin(unpinned)
            #expect(model.pinnedVariants.count == 3)
            #expect(model.pinnedVariants.last == unpinned)
            model.togglePin(unpinned)
            #expect(model.pinnedVariants.count == 2)
            #expect(!model.pinnedVariants.contains(unpinned))
        }

        @Test func aSelectedRuleDrawsItsZonesOnEveryPinnedPlan() async throws {
            let model = try await compareLivingRect()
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
            let model = try await compareLivingRect()
            model.edit("no-lamps")
            #expect(model.mode == .edit)
            #expect(model.activeVariant == "no-lamps")
        }

        @Test func theTableSortsByDifference() async throws {
            let model = try await compareLivingRect()
            #expect(model.displayedRows.map(\.id) == RuleCatalog.standard.rules.map(\.id))
            model.sortsByDifference = true
            #expect(model.displayedRows.map(\.id) == model.comparison?.sortedByDifference().rows.map(\.id))
        }
        @Test func cellsReadAsValueAndScore() async throws {
            let model = try await compareLivingRect()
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
            #expect(CompareText.cell(passing, severity: hard) == ("Pass", nil, nil))
            let (lighting, soft) = try cell("lightingLayers", "no-lamps")
            let score = try #require(lighting.score.map(InspectorText.score))
            let lightingText = CompareText.cell(lighting, severity: soft)
            // The value over the score, then the verdict when it fails; with no measurement, the score alone leads.
            #expect(
                lighting.value == nil
                    ? lightingText.primary == score : lightingText.secondary?.hasPrefix(score) == true)
            let absent = ComparisonTable.Cell(status: .notApplicable, score: nil, value: nil, failureCount: 0)
            #expect(CompareText.cell(absent, severity: hard).primary == "–")
        }
        @Test func anIgnoredHardCellReadsPassWithAMark() {
            let cell = ComparisonTable.Cell(
                status: .ignored, score: nil, value: "0′ 5½″", failureCount: 0, ignoredCount: 1)
            #expect(CompareText.cell(cell, severity: .hard) == ("Pass", nil, "1 ignored"))
            #expect(CompareText.help(cell) == "1 ignored")
            // A soft rule has no score left, and a cell that still fails keeps its value and verdict.
            #expect(CompareText.cell(cell, severity: .soft(weight: 1)) == ("–", nil, "1 ignored"))
            let failing = ComparisonTable.Cell(
                status: .fail, score: nil, value: "0′ 5½″", failureCount: 1, ignoredCount: 2)
            #expect(CompareText.cell(failing, severity: .hard) == ("0′ 5½″", "Fail", "2 ignored"))
        }

        @Test func aCellWithoutIgnoresHasNoMark() {
            let cell = ComparisonTable.Cell(status: .pass, score: nil, value: nil, failureCount: 0)
            #expect(CompareText.cell(cell, severity: .hard) == ("Pass", nil, nil))
            #expect(CompareText.help(cell) == nil)
        }

        @Test func aFailingSoftCellSaysFail() {
            var cell = ComparisonTable.Cell(status: .fail, score: 0.62, value: "2′ 4″", failureCount: 1)
            let soft = Severity.soft(weight: 1)
            let score = InspectorText.score(0.62)
            #expect(CompareText.cell(cell, severity: soft) == ("2′ 4″", "\(score) · Fail", nil))
            #expect(
                CompareText.spoken(cell, severity: soft, rule: "Main walkway", variant: "no-lamps")
                    == "Main walkway, no-lamps: Fail, 2 feet 4 inches, score \(score)")
            cell.status = .pass
            #expect(CompareText.cell(cell, severity: soft) == ("2′ 4″", score, nil))
            #expect(CompareText.spoken(cell, severity: .hard, rule: "Doors", variant: "good") == "Doors, good: Pass")
        }

        /// An edit still committing when Compare All opens is in the table.
        @Test func anEditStillCommittingIsCompared() async throws {
            let model = try await openLivingRect()
            let target = Vec2(x: 3.0, z: 2.6)
            // Runs at once to where it waits for its commit, which has not landed when Compare All opens.
            let edit = Task.immediate { await model.apply(.move(itemID: "armchair-1", position: target)) }
            #expect(model.queuedCommitCount == 1)
            await model.enterCompareAll()
            _ = await edit.value
            #expect(model.comparisonLayouts["good"]?.item("armchair-1")?.position == target)
        }
        @Test func pinnedColumnsComeFirst() async throws {
            let model = try await compareLivingRect()
            let table = try #require(model.comparison)
            model.pinnedVariants = ["good", "walkway-20-inches"]
            let shown = model.displayedColumns.map { table.columns[$0] }
            #expect(shown.count == table.columns.count)
            #expect(shown.prefix(2).map(\.id) == ["good", "walkway-20-inches"])
            let rest = shown.dropFirst(2)
            let firstInvalid = rest.firstIndex { !$0.isValid } ?? rest.endIndex
            #expect(rest[firstInvalid...].allSatisfy { !$0.isValid })
            let valid = rest[..<firstInvalid]
            #expect(zip(valid, valid.dropFirst()).allSatisfy { $0.plainScore >= $1.plainScore })
        }
    }

    /// The shared Compare All table could not be built, so the test that needs it cannot run.
    private struct SharedTableNotBuilt: Error {}
#endif
