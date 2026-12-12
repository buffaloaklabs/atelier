import Foundation
import Testing

@testable import AtelierStudio

/// Where Move House to Folder…'s panel starts (decision 810), over a stand-in container that never reaches iCloud.
final class AppCloudContainerTests {
    private let directory: URL
    private let documents: URL

    init() throws {
        directory = try temporaryDirectory()
        documents = directory.appending(path: "Documents", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @Test func unavailableContainerLeavesThePanelAsItWas() async {
        let start = await HouseFolderPanelStart.resolve(StandInAppCloudContainer())
        #expect(start == HouseFolderPanelStart(directory: nil, madeFolder: nil))
        start.finish(chosen: nil)
    }

    @Test func availableContainerOpensInANewHouseFolder() async throws {
        let start = await HouseFolderPanelStart.resolve(StandInAppCloudContainer(documents: documents))
        let house = documents.appending(path: "House", directoryHint: .isDirectory)
        #expect(start.directory == house)
        #expect(start.madeFolder == house)
        #expect(try FileManager.default.contentsOfDirectory(atPath: house.path).isEmpty)
    }

    @Test func aHouseFolderInUseIsPassedOver() async throws {
        let taken = documents.appending(path: "House")
        try FileManager.default.createDirectory(at: taken, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: taken.appending(path: "house.json"))
        let start = await HouseFolderPanelStart.resolve(StandInAppCloudContainer(documents: documents))
        #expect(start.directory?.lastPathComponent == "House 2")
        #expect(start.madeFolder?.lastPathComponent == "House 2")
    }

    @Test func anEmptyHouseFolderIsOfferedAsItIs() async throws {
        let empty = documents.appending(path: "House")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        try Data().write(to: empty.appending(path: ".DS_Store"))
        let start = await HouseFolderPanelStart.resolve(StandInAppCloudContainer(documents: documents))
        #expect(start.directory?.lastPathComponent == "House")
        #expect(start.madeFolder == nil)
        start.finish(chosen: nil)
        #expect(exists(empty))
    }

    @Test func aCanceledPanelRemovesTheFolderItMade() async throws {
        let start = await HouseFolderPanelStart.resolve(StandInAppCloudContainer(documents: documents))
        let made = try #require(start.madeFolder)
        start.finish(chosen: nil)
        #expect(!exists(made))
    }

    @Test func anotherChoiceRemovesTheFolderItMade() async throws {
        let start = await HouseFolderPanelStart.resolve(StandInAppCloudContainer(documents: documents))
        let made = try #require(start.madeFolder)
        start.finish(chosen: directory.appending(path: "elsewhere"))
        #expect(!exists(made))
    }

    @Test func theChosenFolderIsKept() async throws {
        let start = await HouseFolderPanelStart.resolve(StandInAppCloudContainer(documents: documents))
        let made = try #require(start.madeFolder)
        start.finish(chosen: made)
        #expect(exists(made))
    }

    @Test func aMadeFolderThatFilledIsKept() async throws {
        let start = await HouseFolderPanelStart.resolve(StandInAppCloudContainer(documents: documents))
        let made = try #require(start.madeFolder)
        try Data("{}".utf8).write(to: made.appending(path: "note.json"))
        start.finish(chosen: nil)
        #expect(exists(made))
    }
}
