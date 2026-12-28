import Foundation
import Testing

@testable import AtelierCore

/// In the blueprint look an item naming a piece whose name is given is labeled with it (decision 1886).
struct PieceNameLabelTests {
    /// The room's `good` layout with each item of `pieces` naming that piece.
    private func scene(
        _ pieces: [String: String], names: [String: String], look: PlanOptions.Look = .blueprint,
        room name: String = "living-rect"
    ) throws -> PlanScene {
        let catalog = try FixtureCatalog()
        let room = try catalog.room(name)
        var layout = try catalog.layout(room: name, variant: "good")
        for (id, pieceID) in pieces {
            let index = try #require(layout.items.firstIndex { $0.id == id })
            layout.items[index].pieceID = pieceID
        }
        var options = PlanOptions(look: look)
        options.pieceNames = names
        return PlanSceneBuilder.build(room: room, layout: layout, report: nil, options: options)
    }

    /// The label of each item, its lines joined.
    private func label(of id: String, in scene: PlanScene) -> String? {
        for element in scene.elements where element.subject == id {
            if case .text(let lines, _, _, _, _) = element.shape { return lines.joined(separator: " ") }
        }
        return nil
    }

    @Test func aLinkedItemIsLabeledWithItsPiecesName() throws {
        let scene = try scene(
            ["sofa-1": "made-up-sofa", "plant-1": "made-up-plant", "rug-1": "no-name"],
            names: ["made-up-sofa": "Harbor Sofa", "made-up-plant": "Tall Made-up Olive Tree"])
        #expect(label(of: "sofa-1", in: scene) == "Harbor Sofa")
        #expect(label(of: "plant-1", in: scene) == "Tall Made-up Olive Tree")
        // A piece without a name, and an item with no piece, keep their IDs.
        #expect(label(of: "rug-1", in: scene) == "rug-1")
        #expect(label(of: "coffee-table-1", in: scene) == "coffee-table-1")
        #expect(scene.unplacedLabels.isEmpty)
    }

    @Test func itemsThatWouldReadAlikeAreNumberedByTheirIDs() throws {
        let scene = try scene(
            ["dining-chair-1": "chair", "dining-chair-2": "chair", "dining-table-1": "table"],
            names: ["chair": "Oak Chair", "table": "Oak Table"], room: "dining-rect")
        #expect(label(of: "dining-chair-1", in: scene) == "Oak Chair 1")
        #expect(label(of: "dining-chair-2", in: scene) == "Oak Chair 2")
        #expect(label(of: "dining-table-1", in: scene) == "Oak Table")
        // Numbers that are the same too tell nothing apart, so the whole ID follows the name.
        let same = try self.scene(
            ["armchair-1": "chair", "side-table-1": "table"], names: ["chair": "Oak", "table": "Oak"])
        #expect(label(of: "armchair-1", in: same) == "Oak armchair-1")
        #expect(label(of: "side-table-1", in: same) == "Oak side-table-1")
    }

    @Test func theClassicLookIgnoresNames() throws {
        let named = try scene(["sofa-1": "made-up-sofa"], names: ["made-up-sofa": "Harbor Sofa"], look: .classic)
        let plain = try scene(["sofa-1": "made-up-sofa"], names: [:], look: .classic)
        #expect(SVGPlanWriter.svg(named) == SVGPlanWriter.svg(plain))
    }

    @Test func aNameSplitsBetweenWordsAsEvenlyAsItCan() {
        #expect(SceneBuilder.nameVariants("Sofa") == [["Sofa"]])
        #expect(
            SceneBuilder.nameVariants("Tall Made-up Olive Tree") == [
                ["Tall Made-up Olive Tree"], ["Tall Made-up", "Olive Tree"], ["Tall", "Made-up", "Olive Tree"],
            ])
        #expect(SceneBuilder.outsideVariants("Harbor Sofa").first == ["Harbor Sofa"])
        #expect(SceneBuilder.outsideVariants("Tall Made-up Olive Tree").first == ["Tall Made-up", "Olive Tree"])
    }
}
