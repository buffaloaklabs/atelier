import DrawingRoomLink
import Foundation
import Testing

@testable import AtelierVisionKit

/// The saved scene and the remembered anchors (rulings 13 and 14, decision 528).
struct SceneStoreTests {
    @Test func aSavedSceneComesBack() throws {
        let store = SceneStore(folder: try visionFolder())
        #expect(store.load() == nil)
        let scene = try goodScene()
        try store.save(scene)
        #expect(store.load() == SavedScene(message: scene))
    }

    @Test func aSavedSceneWithAMissingModelShowsABox() throws {
        let store = SceneStore(folder: try visionFolder())
        try store.save(try goodScene())
        let saved = try #require(store.load())
        let pieces = ScenePlacement.pieces(of: saved.message, modelFiles: [:])
        #expect(pieces.first { $0.itemID == "armchair-1" }?.model == nil)
    }

    @Test func aCorruptSavedSceneIsIgnored() throws {
        let folder = try visionFolder()
        let store = SceneStore(folder: folder)
        try Data("not json".utf8).write(to: store.file)
        #expect(store.load() == nil)
        let encoder = JSONEncoder()
        try encoder.encode(SavedScene(version: 2, message: try goodScene())).write(to: store.file)
        #expect(store.load() == nil)
    }

    @Test func anchorsAreRememberedPerRoom() throws {
        let memory = AnchorMemory(folder: try visionFolder())
        #expect(memory.anchor(forRoom: "living-rect") == nil)
        let first = AnchorRecord(anchorID: UUID(), savedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let second = AnchorRecord(anchorID: UUID(), savedAt: Date(timeIntervalSince1970: 1_800_000_100))
        try memory.remember(first, forRoom: "living-rect")
        try memory.remember(second, forRoom: "bedroom-rect")
        #expect(memory.anchor(forRoom: "living-rect") == first)
        let replacement = AnchorRecord(anchorID: UUID(), savedAt: Date(timeIntervalSince1970: 1_800_000_200))
        try memory.remember(replacement, forRoom: "living-rect")
        #expect(memory.anchor(forRoom: "living-rect") == replacement)
        #expect(memory.anchor(forRoom: "bedroom-rect") == second)
        try memory.forget(room: "living-rect")
        #expect(memory.anchor(forRoom: "living-rect") == nil)
        #expect(memory.anchor(forRoom: "bedroom-rect") == second)
    }
}
