import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `ListingScript`'s made-up photo parts and reading, and the stand-ins they bind (decision 1336).
final class ScriptedListingServicesTests {
    private let folder: URL

    init() throws { folder = try temporaryDirectory() }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// The script's services over made-up files, each holding its own name.
    private func services(_ name: String) throws -> ListingServices {
        func file(_ name: String) throws -> URL {
            let url = folder.appending(path: name)
            try Data(name.utf8).write(to: url)
            return url
        }
        var assets = ScriptedListingServices.Assets(
            model: try file("model.usdz"), generatedModel: try file("generated.usdz"),
            productPhoto: try file("product.png"), roomPhoto: try file("room.png"))
        assets.busy = .init(
            photo: try file("busy.png"), cutOut: try file("cut-out.png"), edited: try file("edited.png"))
        return try ScriptedListingServices(
            scriptAt: fixtureCatalog.root.appending(path: "studio/\(name)"), assets: assets,
            catalogURL: folder.appending(path: "catalog")
        ).services
    }

    @Test func aScriptWithSubjectsBindsTheStandIns() async throws {
        let services = try services("listing-script-offer-busy.json")
        let finder = try #require(services.subjects as? StandInSubjectFinder)
        let instructor = try #require(services.instructor as? StandInPhotoInstructor)
        #expect(instructor.modelNames == ["stand-in"])
        #expect(services.editor == nil)

        // The page's first photo is the busy one, served as the made-up busy photo; the others have no parts.
        let served = folder.appending(path: "served")
        try await services.transport.download(
            URL(string: "https://images.example.com/made-up-lounge-chair/1.jpg")!, to: served, maximumBytes: 1000
        ) { _ in }
        #expect(try String(contentsOf: served, encoding: .utf8) == "busy.png")
        let busy = folder.appending(path: "0-1.jpg")
        let subjects = try #require(await finder.subjects(in: busy))
        #expect(subjects.numbers == [1, 2, 3])
        #expect(await finder.subjects(in: folder.appending(path: "1-2.jpg")) == nil)

        // The made-up reading keeps the chair alone, and the cut-out is the made-up one.
        let outcome = await instructor.read(
            PhotoInstructionRequest(
                productName: "Made-Up Lounge Chair", kind: "armchair", selectionLines: [], photo: busy,
                markedPhoto: busy, numbers: subjects.numbers, instruction: nil), modelName: "stand-in")
        #expect(outcome.reading?.keep == [1])
        #expect(outcome.reading?.instruction == "Isolate the lounge chair; remove the side table and the plant.")
        let cutOut = folder.appending(path: "prepared.png")
        _ = try await finder.cutOut(busy, keeping: [1], into: cutOut)
        #expect(try String(contentsOf: cutOut, encoding: .utf8) == "cut-out.png")
    }

    /// Only the script that asks for an editor has one, and its every edit is the made-up image (decision 1339).
    @Test func aScriptWithAnEditorBindsTheStandIn() async throws {
        let services = try services("listing-script-offer-edit.json")
        #expect(services.subjects != nil && services.instructor != nil)
        let editor = try #require(services.editor as? StandInPhotoEditor)
        let task = try await editor.submit(photo: folder.appending(path: "0-1.jpg"), instruction: "Made up.")
        let edited = try await editor.waitForEdit(task, into: folder.appending(path: "edited"))
        #expect(try String(contentsOf: edited.file, encoding: .utf8) == "edited.png")
    }

    /// The script that loses its edit starts it and never gives its image (decision 1791).
    @Test func aScriptThatLosesItsEditNeverGivesTheImage() async throws {
        let editor = try #require(try services("listing-script-offer-edit-lost.json").editor)
        let task = try await editor.submit(photo: folder.appending(path: "0-1.jpg"), instruction: "Made up.")
        await #expect(throws: GenerationError.downloadFailed("the connection was lost")) {
            _ = try await editor.waitForEdit(task, into: folder.appending(path: "edited"))
        }
    }

    /// Every other script names no parts, so its sheet shows no box and its screenshots do not change.
    @Test func aScriptWithoutThemLeavesTheBoxHidden() throws {
        let studio = fixtureCatalog.root.appending(path: "studio")
        let names = try FileManager.default.contentsOfDirectory(atPath: studio.path)
            .filter { $0.hasPrefix("listing-script") }
            .filter {
                ![
                    "listing-script-offer-busy.json", "listing-script-offer-edit.json",
                    "listing-script-offer-edit-lost.json",
                ].contains($0)
            }
        #expect(names.count >= 11)
        for name in names {
            let services = try services(name)
            #expect(services.subjects == nil, "\(name)")
            #expect(services.instructor == nil, "\(name)")
            #expect(services.editor == nil, "\(name)")
        }
    }
}
