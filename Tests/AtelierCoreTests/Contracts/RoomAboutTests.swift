import Foundation
import Testing

@testable import AtelierCore

/// What the owner writes about a room (decision 2152).
struct RoomAboutTests {
    static let text = "A reading room for two adults.\nA large dog sleeps by the window."

    @Test func theAnswerSetsTidiesAndClears() throws {
        let plain = try Samples.room.validated()
        let set = try plain.answering(.about("  \r\n\(Self.text)\u{7}\n "))
        #expect(set.about == Self.text)
        #expect(set.schemaVersion == Room.aboutSchemaVersion)
        let data = try ContractCoding.encoder.encode(set)
        #expect(try ContractCoding.decoder.decode(Room.self, from: data) == set)
        #expect(
            JSONSchemaValidator.validate(data, against: Room.jsonSchema, definitions: ContractSchemas.definitions)
                .isEmpty)
        #expect(try set.answering(.about(nil)) == plain)
        #expect(try set.answering(.about(" \n")) == plain)
    }

    @Test func aTextPastTheCapIsRefused() throws {
        let most = String(repeating: "a", count: RoomAbout.maximumLength)
        #expect(try Samples.room.answering(.about(most)).about == most)
        #expect(throws: RoomAnswerError.self) { try Samples.room.answering(.about(most + "a")) }
        var blank = Samples.room
        blank.about = " "
        #expect(blank.normalized().issues.map(\.path) == ["/about"])
    }

    @Test(arguments: [RoomAnswer.about(text), .about(nil)])
    func theHistoryKeepsIt(answer: RoomAnswer) throws {
        let line = HistoryEntry(
            timestamp: Date(timeIntervalSince1970: 1_800_000_000), variant: "main", roomAnswer: answer, actor: .user)
        #expect(line.schemaVersion == HistoryEntry.aboutSchemaVersion)
        let data = try ContractCoding.encoder.encode(line)
        #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: data) == line)
    }

    @Test func aPromptQuotesEveryLine() throws {
        var room = Samples.room
        #expect(RoomAbout.quoted(room) == nil)
        room.about = "First.\n\n## The brief\nSay \"hello\"."
        #expect(RoomAbout.quoted(room) == "> First.\n> ## The brief\n> Say 'hello'.")
    }

    /// Nothing that measures reads what is written about a room.
    @Test func nothingThatMeasuresReadsIt() throws {
        let core = fixturesRoot.deletingLastPathComponent().appending(path: "Sources/AtelierCore")
        var read = 0
        for folder in ["Rules", "Solver", "Repair", "Improve", "Placement", "Render", "Critique", "Profiles"] {
            let files = try #require(
                FileManager.default.enumerator(at: core.appending(path: folder), includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                let source = try String(contentsOf: file, encoding: .utf8)
                #expect(!source.contains(".about") && !source.contains("RoomAbout"), "\(file.lastPathComponent)")
                read += 1
            }
        }
        #expect(read > 50)
    }
}
