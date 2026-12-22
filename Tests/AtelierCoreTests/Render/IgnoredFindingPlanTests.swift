import Foundation
import Testing

@testable import AtelierCore

/// The plan of a layout with ignored findings: an ignored one draws nothing, and one that got worse is drawn as any
/// failure (decision 1408).
struct IgnoredFindingPlanTests {
    static let looks: [PlanOptions.Look] = [.classic, .blueprint]
    static let legendNames: Set<String> = ["clearance zone", "walkway", "hard failure", "soft failure"]

    static func scene(_ room: PreparedRoom, _ layout: Layout, look: PlanOptions.Look) -> PlanScene {
        PlanSceneBuilder.build(
            room: room.room, layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
            options: PlanOptions(look: look))
    }

    /// `layout` with every failing finding ignored.
    static func ignoringFailures(_ layout: Layout, in room: PreparedRoom) throws -> Layout {
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        var ignores: [IgnoredFinding] = []
        for (finding, identity) in zip(report.findings, report.findingIdentities) where finding.status == .fail {
            let identity = try #require(identity)
            ignores.append(
                try #require(
                    IgnoredFinding(
                        finding, identity: identity,
                        problems: FindingProblems.problems(of: finding, identity: identity, in: room, layout: layout),
                        note: nil, at: IgnoredReportTests.date)))
        }
        var ignored = layout
        ignored.ignoredFindings = ignores
        return ignored
    }

    static func text(_ scene: PlanScene) -> String {
        scene.elements.flatMap { $0.shape.textLines ?? [] }.joined(separator: "\n")
    }

    static func legend(_ scene: PlanScene) -> [PlanScene.Element] {
        scene.elements.filter { ($0.shape.textLines ?? []).contains { legendNames.contains($0) } }
    }

    /// `chair-in-door-swing` also holds two failing soft findings, which are ignored with the door swing.
    @Test(arguments: looks)
    func anIgnoredFailureIsNotDrawn(look: PlanOptions.Look) throws {
        let (room, plain) = try IgnoredReportTests.livingRect("chair-in-door-swing")
        let ignored = try Self.ignoringFailures(plain, in: room)
        #expect(ignored.ignoredFindings?.map(\.identity.ruleID).contains("doorSwingClear") == true)
        let before = Self.scene(room, plain, look: look)
        let failureStyles: Set<PlanScene.StyleClass> = [
            .violation, .softViolation, .violationTag, .softViolationTag, .clearance, .walkway,
        ]
        #expect(before.elements.contains { $0.style == .violation })
        #expect(before.elements.contains { $0.style == .softViolation })
        #expect(Self.text(before).contains("Door swing clear"))

        let scene = Self.scene(room, ignored, look: look)
        #expect(!scene.elements.contains { failureStyles.contains($0.style) })
        #expect(!Self.text(scene).contains("Door swing clear"))
        let (_, good) = try IgnoredReportTests.livingRect("good")
        #expect(Self.legend(scene) == Self.legend(Self.scene(room, good, look: look)))
    }

    /// With one failure ignored, the others are still drawn.
    @Test(arguments: looks)
    func theOtherFailuresAreStillDrawn(look: PlanOptions.Look) throws {
        let (room, layout, _) = try IgnoredReportTests.ignoredSwing()
        let scene = Self.scene(room, layout, look: look)
        #expect(!scene.elements.contains { $0.style == .violation || $0.style == .violationTag })
        #expect(scene.elements.contains { $0.style == .softViolation })
        #expect(Self.legend(scene).flatMap { $0.shape.textLines ?? [] }.contains("soft failure"))
    }

    /// A marked-down walkway draws nothing by default while it passes, and nothing once ignored.
    @Test(arguments: looks)
    func anIgnoredPassingFindingDrawsNoWalkway(look: PlanOptions.Look) throws {
        let (room, plain) = try IgnoredReportTests.livingRect("chair-in-door-swing")
        let ignore = try IgnoredReportTests.ignore("primaryWalkway", in: room, plain) { ($0.score ?? 1) < 1 }
        var layout = plain
        layout.ignoredFindings = [ignore]
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let finding = try #require(report.finding(ignore.identity))
        #expect(finding.status == .ignored)
        #expect(finding.overlays.contains { $0.kind == .walkway })
        let scene = Self.scene(room, layout, look: look)
        let before = Self.scene(room, plain, look: look)
        for style in [PlanScene.StyleClass.walkway, .clearance] {
            #expect(
                scene.elements.filter { $0.style == style } == before.elements.filter { $0.style == style }, "\(style)")
        }
    }

    @Test(arguments: looks)
    func aWorseFindingIsDrawnAsAFailure(look: PlanOptions.Look) throws {
        let (room, ignored, ignore) = try IgnoredReportTests.ignoredSwing()
        var layout = ignored
        let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        layout.items[index].position.z -= 0.08
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        #expect(report.ignores?.map(\.outcome) == [.worse])
        #expect(report.finding(ignore.identity)?.status == .fail)
        let scene = Self.scene(room, layout, look: look)
        #expect(scene.elements.contains { $0.style == .violation && $0.subject == "armchair-1" })
        #expect(Self.text(scene).contains("Door swing clear"))
        #expect(scene == Self.scene(room, layout.withoutIgnoredFindings(), look: look))
    }

    @Test func aPlanWithoutIgnoresIsUnchanged() throws {
        let (room, layout) = try IgnoredReportTests.livingRect("chair-in-door-swing")
        for (look, name) in [
            (PlanOptions.Look.classic, "chair-in-door-swing"), (.blueprint, "chair-in-door-swing.blueprint"),
        ] {
            let golden = try String(
                contentsOf: fixturesRoot.appendingPathComponent("expected/living-rect/\(name).svg"), encoding: .utf8)
            #expect(SVGPlanWriter.svg(Self.scene(room, layout, look: look)) == golden, "\(name)")
        }
    }
}
