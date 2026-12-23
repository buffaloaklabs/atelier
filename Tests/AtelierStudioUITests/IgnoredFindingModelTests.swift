#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    /// Ignoring and restoring a finding from the inspector, on `living-rect/chair-in-door-swing` in a fixture house
    /// (decision 1413).
    @MainActor
    struct IgnoredFindingModelTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openBroken() async throws -> (model: StudioModel, swing: FindingIdentity) {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            model.selectVariant("chair-in-door-swing")
            await model.waitForVariants()
            return (model, try identity(in: model) { $0.ruleID == "doorSwingClear" })
        }

        /// The identity of the first finding in the session's report that `matches`.
        private func identity(
            in model: StudioModel, where matches: (RuleFinding) -> Bool
        ) throws -> FindingIdentity {
            let report = try #require(model.session?.report)
            let index = report.findings.firstIndex(where: matches)
            return try #require(index.flatMap { report.findingIdentities[$0] })
        }

        private func swing(in model: StudioModel) throws -> RuleFinding {
            try #require(model.session?.report.findings.first { $0.ruleID == "doorSwingClear" })
        }

        private func moveChair(_ model: StudioModel, x: Double = 0, z: Double = 0) async throws {
            let chair = try #require(model.session?.layout.item("armchair-1")).position
            await model.apply(.move(itemID: "armchair-1", position: chair + Vec2(x: x, z: z)))
        }

        @Test func ignoringMakesTheLayoutValidAndIsUndoable() async throws {
            let (model, swing) = try await openBroken()
            #expect(model.session?.report.isValid == false)
            await model.ignoreFinding(swing, note: "We never open it all the way.")
            #expect(model.session?.report.isValid == true)
            #expect(model.ignoredRows.count == 1)
            #expect(model.ignoredRows.first?.ignore.note == "We never open it all the way.")
            #expect(model.session?.undoName == "Ignore Door swing clear")
            #expect(model.notice == nil)
            await model.undo()
            #expect(model.session?.report.isValid == false)
            #expect(model.ignoredRows.isEmpty)
        }

        @Test func restoringBringsTheFailureBack() async throws {
            let (model, swing) = try await openBroken()
            await model.ignoreFinding(swing, note: "")
            #expect(model.ignoredRows.first?.ignore.note == nil)
            await model.restoreFinding(swing)
            #expect(model.session?.report.isValid == false)
            #expect(model.ignoredRows.isEmpty)
            #expect(model.session?.undoName == "Restore Door swing clear")
            // Nothing left to restore, so nothing is written.
            let history = try house.store(forRoom: "living-rect").history().count
            await model.restoreFinding(swing)
            #expect(try house.store(forRoom: "living-rect").history().count == history)
        }

        @Test func ignoringAFindingThatIsGoneSetsANotice() async throws {
            let (model, swing) = try await openBroken()
            let clear = try #require(fixtureCatalog.layout(room: "living-rect", variant: "good").item("armchair-1"))
            await model.apply(.move(itemID: "armchair-1", position: clear.position))
            let step = try #require(model.session?.undoName)
            let layout = model.session?.layout
            await model.ignoreFinding(swing, note: "")
            #expect(model.notice?.message == "That finding no longer applies.")
            #expect(model.session?.undoName == step)
            #expect(model.session?.layout == layout)
        }

        @Test func theSavedLayoutHoldsTheIgnore() async throws {
            let (model, swing) = try await openBroken()
            await model.ignoreFinding(swing, note: "")
            let saved = try house.store(forRoom: "living-rect").layout(variant: "chair-in-door-swing")
            #expect(saved.ignoredFindings?.map(\.identity) == [swing])
            #expect(saved.schemaVersion == Layout.ignoredFindingsSchemaVersion)
        }

        /// A finding that came back worse is offered again, its note kept in the field, and is ignored at its new value.
        @Test func aWorseFindingIsOfferedAgain() async throws {
            let (model, swing) = try await openBroken()
            await model.ignoreFinding(swing, note: "Opens halfway.")
            #expect(IgnoreOffer.offered(try self.swing(in: model), model: model) == nil)
            try await moveChair(model, z: -0.08)
            let worse = try self.swing(in: model)
            #expect(worse.status == .fail)
            guard case .worse = model.ignoredRows.first?.state else {
                Issue.record("not worse")
                return
            }
            #expect(IgnoreOffer.offered(worse, model: model) == worse)
            model.requestIgnore(swing)
            let request = try #require(model.ignoreRequest)
            #expect(request.identity == swing && request.note == "Opens halfway.")
            let old = try #require(model.ignoredRows.first?.ignore.value)
            await model.ignoreFinding(request.identity, note: request.note)
            #expect(try self.swing(in: model).status == .ignored)
            // The chair is too near the door now as well, which this ignore does not hide.
            let failing = try #require(model.session?.report).findings.filter {
                $0.severity == .hard && $0.status == .fail
            }
            #expect(failing.map(\.ruleID) == ["doorApproachClear"])
            #expect(model.ignoredRows.map(\.state) == [.ignored])
            #expect(try #require(model.ignoredRows.first?.ignore.value) > old)
        }

        /// The operation is built when the commit runs, so a move still landing is in the value stored.
        @Test func anIgnoreReadsTheLayoutAMoveStillLandingLeaves() async throws {
            let (model, swing) = try await openBroken()
            let index = try #require(model.session?.report.findingIdentities.firstIndex(of: swing))
            let before = try #require(
                model.session?.report.findings[index].measurements.first { $0.key == swing.key }?.value)
            // Runs at once to where it waits for its commit, so the move is queued and has not landed when the ignore
            // is asked for (decision 1444).
            let edit = Task.immediate { try await self.moveChair(model, z: -0.08) }
            #expect(model.queuedCommitCount == 1 && model.session?.canUndo == false)
            await model.ignoreFinding(swing, note: "")
            try await edit.value
            #expect(model.ignoredRows.map(\.state) == [.ignored])
            #expect(try #require(model.ignoredRows.first?.ignore.value) > before + 0.05)
        }

        /// A popover's late dismissal ends its own line's request and no other's.
        @Test func aDismissalLeavesAnotherLinesRequest() async throws {
            let (model, swing) = try await openBroken()
            let other = try identity(in: model) { $0.ruleID != swing.ruleID && IgnoredFindingText.canIgnore($0) }
            model.requestIgnore(other)
            IgnoreOffer.dismiss(swing, model: model)
            #expect(IgnoreOffer.isAsking(about: other, model: model))
            IgnoreOffer.dismiss(other, model: model)
            #expect(model.ignoreRequest == nil)
        }

        @Test func aDormantRowIsListedAndCanBeRestored() async throws {
            let (model, swing) = try await openBroken()
            await model.ignoreFinding(swing, note: "")
            let clear = try #require(fixtureCatalog.layout(room: "living-rect", variant: "good").item("armchair-1"))
            await model.apply(.move(itemID: "armchair-1", position: clear.position))
            #expect(model.ignoredRows.map(\.state) == [.dormant])
            await model.restoreFinding(swing)
            #expect(model.ignoredRows.isEmpty)
        }

        @Test func nothingIsOfferedDuringADrag() async throws {
            let (model, swing) = try await openBroken()
            let failing = try self.swing(in: model)
            #expect(IgnoreOffer.offered(failing, model: model) == failing)
            let start = try #require(model.session?.layout.item("sofa-1")).position
            model.beginDrag(itemID: "sofa-1", at: start)
            model.drag(to: start + Vec2(x: 0.01, z: 0))
            #expect(IgnoreOffer.offered(failing, model: model) == nil)
            model.requestIgnore(swing)
            #expect(model.ignoreRequest == nil)
            await model.ignoreFinding(swing, note: "")
            #expect(model.session?.layout.ignoredFindings == nil)
            await model.endDrag()
        }

        /// A finding the last edit removed, or one that passes, has nothing to ignore.
        @Test func onlyAFindingThatCanBeIgnoredIsOffered() async throws {
            let (model, _) = try await openBroken()
            #expect(IgnoreOffer.offered(nil, model: model) == nil)
            let passing = try #require(
                model.session?.report.findings.first { $0.severity == .hard && $0.status == .pass })
            #expect(IgnoreOffer.offered(passing, model: model) == nil)
        }

        /// Two findings can be equal in all they hold and differ in `occurrence` alone, so a line carries its identity.
        @Test func equalFindingsKeepTheirOwnIdentities() async throws {
            let (model, swing) = try await openBroken()
            var report = try #require(model.session?.report)
            report.findings.append(try self.swing(in: model))
            for delta in [nil, ReportDelta(before: report, after: report)] {
                let lines = InspectorText.findings(report, delta: delta).attention
                    .filter { $0.change.after?.ruleID == swing.ruleID }
                #expect(lines.map(\.change.identity?.occurrence) == [0, 1])
            }
        }

        /// `--now` dates `--ignore-finding`'s ignores, so a screenshot does not change with the day.
        @Test func anIgnoreAtLaunchHasTheDateGiven() async throws {
            let (model, swing) = try await openBroken()
            let date = Date(timeIntervalSince1970: 1_796_000_000)
            await model.ignoreAtLaunch([IgnoreFindingLaunch(ruleID: "doorSwingClear", note: "Never used.")], at: date)
            #expect(model.ignoredRows.map(\.id) == [swing])
            #expect(model.ignoredRows.first?.ignore.ignoredAt == date)
        }

        @Test func aNoteIsCutWhereTheOwnerSeesIt() {
            let long = String(repeating: "a", count: IgnoredFinding.maximumNoteLength + 5)
            #expect(IgnorePopover.capped(long).count == IgnoredFinding.maximumNoteLength)
            #expect(IgnorePopover.capped("Short.") == "Short.")
        }

        /// The popover and the open group draw.
        @Test func thePopoverAndTheGroupRender() async throws {
            let (model, swing) = try await openBroken()
            model.requestIgnore(swing)
            let popover = IgnorePopover(model: model, request: try #require(model.ignoreRequest))
            #expect(ImageRenderer(content: popover).cgImage.map { $0.height > 80 } == true)
            await model.ignoreFinding(swing, note: "Opens halfway.")
            model.showsIgnoredFindings = true
            let group = IgnoredGroup(model: model).frame(width: 268)
            #expect(ImageRenderer(content: group).cgImage != nil)
        }
    }
#endif
