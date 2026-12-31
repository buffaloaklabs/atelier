import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// One judgment for the products that show one photo, such as a bed's sizes (decision 2143), over the pass tests'
/// stand-ins: no model, no network.
struct SharedJudgmentsTests {
    static let photo = "https://img.example.com/shared.jpg"
    static let transport = StandInTransport([photo: .body(Data("photo".utf8))])

    static func record(_ id: String, name: String, photo: String? = photo, category: String? = nil) -> FeedRecord {
        var record =
            category.map { SuggestionNormalizerTests.record(id, category: $0) } ?? SuggestionNormalizerTests.record(id)
        record.name = name
        record.photoURLs = photo.map { [$0] } ?? []
        return record
    }

    static func run(
        _ records: [FeedRecord], store: SuggestionStore, recorder: SuggestionIndexPassTests.Recorder,
        transport: StandInTransport = transport, retriesPhotos: Bool = false, limit: Int? = nil, hash: String = "hash-1"
    ) async throws -> (SuggestionPassSummary, SuggestionPassLog) {
        var pass = SuggestionIndexPassTests.pass(
            store, judge: recorder.judge(hash: hash), transport: transport, limit: limit)
        pass.records = records
        pass.retriesPhotos = retriesPhotos
        return try await SuggestionIndexPassTests.run(pass)
    }

    @Test func theSizesOfOneProductAreJudgedOnce() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let recorder = SuggestionIndexPassTests.Recorder()
        let sizes = ["Small", "Medium", "Large"].map { Self.record("S-\($0)", name: "Example Harbor Sofa, \($0)") }
        let (summary, log) = try await Self.run(sizes, store: store, recorder: recorder)
        #expect(recorder.requests.withLock { $0.count } == 1)
        #expect(summary.judged == 1)
        #expect(summary.shared == 2)
        #expect(summary.calls == 1)
        #expect(summary.remaining == 0)
        #expect(try log.info()?.shared == 2)
        let lines = try store.judgments()
        #expect(lines.count == 3)
        let asked = try #require(lines.values.first { $0.sharedFrom == nil })
        for line in lines.values where line.sharedFrom != nil {
            #expect(line.sharedFrom == asked.productID)
            #expect(line.judgment == asked.judgment)
            #expect(line.photoSHA256 == asked.photoSHA256)
        }
        // A later pass finds nothing to judge, and a size new to the catalog takes the judgment there is.
        let later = sizes + [Self.record("S-XL", name: "Example XL Harbor Sofa")]
        let (second, _) = try await Self.run(later, store: store, recorder: recorder)
        #expect(second.calls == 0)
        #expect(second.shared == 1)
        // Another prompt judges the product again, once.
        let (third, _) = try await Self.run(later, store: store, recorder: recorder, hash: "hash-2")
        #expect(third.judged == 1)
        #expect(third.shared == 3)
    }

    /// A size whose turn has not come when the pass stops, and one whose own call failed, take the judgment too.
    @Test func everySizeWaitingSharesAtOnce() async throws {
        let small = Self.record("S-Small", name: "Example Harbor Sofa, Small")
        let large = Self.record("S-Large", name: "Example Harbor Sofa, Large")
        let other = Self.record("L", name: "Example Loft Sofa", photo: "https://img.example.com/other.jpg")
        let stopped = SuggestionStore(dataDirectory: try temporaryDirectory())
        let (first, _) = try await Self.run(
            [small, other, large], store: stopped, recorder: SuggestionIndexPassTests.Recorder(), limit: 1)
        #expect(first.judged == 1)
        #expect(first.remaining == (first.shared == 1 ? 1 : 2))
        let (rest, _) = try await Self.run(
            [small, other, large], store: stopped, recorder: SuggestionIndexPassTests.Recorder())
        #expect(first.shared + rest.shared == 1)
        #expect(rest.remaining == 0)

        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let (second, log) = try await Self.run(
            [small, large], store: store, recorder: SuggestionIndexPassTests.Recorder([.answer]))
        #expect(second.calls == 2)
        #expect(second.judged == 1)
        #expect(second.shared == 1)
        #expect(second.remaining == 0)
        #expect(try log.info()?.failures.isEmpty == true)
    }

    /// The picture a store shows for a product that has none, a photo of a room and a photo that did not download say
    /// nothing about another product, and neither does one photo of a sofa and a chair.
    @Test(arguments: [
        record("S2", name: "Example Loft Sofa"), record("S3", name: "Example Harbor Sectional Sofa"),
        record("S4", name: "Example Harbor Sofa", photo: "https://img.example.com/other.jpg"),
        record("S5", name: "Example Harbor Sofa", category: "Dining Chairs"),
    ])
    func unlikeProductsAreEachJudged(other: FeedRecord) async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let (summary, _) = try await Self.run(
            [Self.record("S1", name: "Example Harbor Sofa"), other], store: store,
            recorder: SuggestionIndexPassTests.Recorder())
        #expect(summary.judged == 2)
        #expect(summary.shared == 0)
        #expect(summary.remaining == 0)
    }

    @Test func aPhotoThatDidNotDownloadSharesNothing() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let sizes = ["Small", "Large"].map { Self.record("S-\($0)", name: "Example Harbor Sofa, \($0)") }
        let (summary, _) = try await Self.run(
            sizes, store: store, recorder: SuggestionIndexPassTests.Recorder(), transport: StandInTransport())
        #expect(summary.judged == 2)
        #expect(summary.shared == 0)
    }

    /// A judgment made of the photo a product showed before says nothing of the one it shows now.
    @Test func aChangedPhotoSharesNothing() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let new = "https://img.example.com/new.jpg"
        let transport = StandInTransport([Self.photo: .body(Data("photo".utf8)), new: .body(Data("new".utf8))])
        _ = try await Self.run(
            [Self.record("S-Small", name: "Example Harbor Sofa, Small")], store: store,
            recorder: SuggestionIndexPassTests.Recorder(), transport: transport)
        let now = ["Small", "Large"].map { Self.record("S-\($0)", name: "Example Harbor Sofa, \($0)", photo: new) }
        let (summary, _) = try await Self.run(
            now, store: store, recorder: SuggestionIndexPassTests.Recorder(), transport: transport)
        #expect(summary.judged == 1)
        #expect(summary.shared == 0)
    }

    struct OtherSource: SuggestionSource {
        var id: String { "other" }
        var fileExtensions: [String] { ["csv"] }
        var terms: SuggestionSourceTerms { SuggestionIndexPassTests.TermsSource(keepsPhotos: false).terms }
        func read(_ data: Data) -> FeedReadResult { MadeUpFeedReader.read(data) }
    }

    @Test func anotherSourcesJudgmentIsNotShared() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        var theirs = SuggestionNormalizerTests.record("T1", source: "other")
        theirs.name = "Example Harbor Sofa, Small"
        theirs.photoURLs = [Self.photo]
        var pass = SuggestionIndexPassTests.pass(
            store, judge: SuggestionIndexPassTests.Recorder().judge(), transport: Self.transport)
        pass.source = OtherSource()
        pass.records = [theirs]
        #expect(try await SuggestionIndexPassTests.run(pass).0.judged == 1)
        let (summary, _) = try await Self.run(
            [Self.record("S-Large", name: "Example Harbor Sofa, Large")], store: store,
            recorder: SuggestionIndexPassTests.Recorder())
        #expect(summary.judged == 1)
        #expect(summary.shared == 0)
    }

    @Test func aProductJudgedOnItsTextTakesTheJudgmentThatSawThePhoto() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let sizes = ["Small", "Large"].map { Self.record("S-\($0)", name: "Example Harbor Sofa, \($0)") }
        _ = try await Self.run(
            sizes, store: store, recorder: SuggestionIndexPassTests.Recorder(), transport: StandInTransport())
        let (summary, _) = try await Self.run(
            sizes, store: store, recorder: SuggestionIndexPassTests.Recorder(), retriesPhotos: true)
        #expect(summary.judged == 1)
        #expect(summary.shared == 1)
        #expect(try store.judgments().values.allSatisfy { $0.photoSHA256 != nil })
    }

    @Test(arguments: [
        ("Example Bed, Queen", "Example Bed, California King", true),
        ("Example Queen Size Bed", "Example King Size Bed", true),
        ("Example Rug 5' x 8'", "Example Rug, 9' x 12'", true),
        ("Example Heron Print, 12×16 in, framed", "Example Heron Print, 14×18 in, unframed", true),
        ("Example Maker Harbor Rug", "Example Maker Loft Rug", false),
        ("Harbor Sofa", "Harbor Sofa with Chaise", false),
    ])
    func namesWithoutTheirSize(first: String, second: String, same: Bool) {
        #expect(
            (SharedJudgments.nameWithoutSize(first) == SharedJudgments.nameWithoutSize(second)) == same)
    }

    @Test func aNameOfOnlyASizeIsNoName() {
        #expect(SharedJudgments.nameWithoutSize("Queen Size, 60 x 80 in").isEmpty)
    }

    /// A line written before the field reads, and a line with none writes none.
    @Test func aLineWithoutTheFieldReads() throws {
        let line = SuggestionJudgmentLine(
            productID: "a", judgment: SuggestionIndexPassTests.judgment, model: "stand-in", promptVersion: 1,
            promptHash: "h", profileVersions: [:], photoSHA256: "d", date: Date(timeIntervalSince1970: 0))
        let data = try ContractCoding.encoder.encode(line)
        #expect(!String(decoding: data, as: UTF8.self).contains("sharedFrom"))
        #expect(try ContractCoding.decoder.decode(SuggestionJudgmentLine.self, from: data) == line)
        #expect(!String(decoding: data, as: UTF8.self).contains("photoURL"))
        let shared = line.shared(with: "b", at: line.date)
        #expect(shared.shared(with: "c", at: line.date).sharedFrom == "a")
    }
}
