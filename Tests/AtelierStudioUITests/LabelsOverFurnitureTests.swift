#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// Labels that cover a piece of furniture they do not name, over every fixture layout in the studio's own plan.
    struct LabelsOverFurnitureTests {
        /// "<label> over <item>" for each label with a leader whose text covers an item other than a rug.
        static func covered(_ scene: PlanScene, layout: Layout) -> [String] {
            guard let frame = scene.frame else { return [] }
            let items = layout.items.filter { $0.kind != .rug }.map { item in
                let box = PlanScene.drawnBox(of: item, pixelsPerMeter: frame.pixelsPerMeter)
                return (
                    item.id,
                    ConvexShape(
                        vertices: box.corners.map {
                            let point = frame.scenePoint($0)
                            return Vec2(x: point.x, z: point.y)
                        })
                )
            }
            let led = Set(
                scene.elements.compactMap { element -> String? in
                    if case .circle(_, let radius) = element.shape, radius == 1.8 { return element.subject }
                    return nil
                })
            return scene.elements.flatMap { element -> [String] in
                guard let subject = element.subject, led.contains(subject), element.style == .label,
                    case .text(let lines, let position, let anchor, let size, _) = element.shape
                else { return [] }
                let box = PlanScene.textBox(
                    lines: lines, at: position, anchor: anchor, fontSize: size, monospaced: true)
                let text = ConvexShape(
                    vertices: [
                        Vec2(x: box.minX, z: box.minY), Vec2(x: box.maxX, z: box.minY),
                        Vec2(x: box.maxX, z: box.maxY), Vec2(x: box.minX, z: box.maxY),
                    ])
                return items.filter { $0.0 != subject && $0.1.overlaps(text) }.map { "\(subject) over \($0.0)" }
            }
        }

        private static func scene(_ room: String, _ variant: String) throws -> (scene: PlanScene, layout: Layout) {
            let catalog = try FixtureCatalog()
            let plan = try catalog.room(room)
            let layout = try catalog.layout(room: room, variant: variant)
            var options = StudioModel.planOptions
            options.look = .blueprint
            let report = RuleCatalog.standard.evaluate(room: plan, layout: layout)
            return (PlanSceneBuilder.build(room: plan, layout: layout, report: report, options: options), layout)
        }

        /// Decision 2123: at the largest size the only free spots were over an armchair.
        @Test(arguments: ["good", "ottoman-at-fireplace", "tv-over-fireplace"])
        func theFireplacesLabelIsOffTheArmchair(_ variant: String) throws {
            let (scene, layout) = try Self.scene("living-l-shaped", variant)
            #expect(Self.covered(scene, layout: layout).isEmpty)
        }

        /// During a drag the labels are placed once (decision 2127): the same scene where every label has a clean spot,
        /// and off the armchair too.
        @Test func labelsPlacedOnceAreTheSameWhereAllAreClean() throws {
            let catalog = try FixtureCatalog()
            let room = try catalog.room("living-l-shaped")
            let layout = try catalog.layout(room: "living-l-shaped", variant: "good")
            var options = StudioModel.planOptions
            let scene = PlanSceneBuilder.build(room: room, layout: layout, report: nil, options: options)
            options.placesLabelsOnce = true
            #expect(scene.unplacedLabels.isEmpty)
            #expect(PlanSceneBuilder.build(room: room, layout: layout, report: nil, options: options) == scene)
        }

        /// A ratchet over every fixture layout, 112 before decision 2123: lower it when a change clears more.
        @Test func fewLabelsCoverFurniture() throws {
            let catalog = try FixtureCatalog()
            var covered: [String] = []
            for room in catalog.rooms() {
                for variant in catalog.layouts(forRoom: room) {
                    let (scene, layout) = try Self.scene(room, variant)
                    covered += Self.covered(scene, layout: layout).map { "\(room)/\(variant): \($0)" }
                }
            }
            #expect(covered.count <= 42, "\(covered)")
        }
    }
#endif
