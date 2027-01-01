import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A host that refuses a photo is asked for no more in the pass (decision 2150).
struct PhotoHostsTests {
    private let url = URL(string: "https://img.example.com/a.jpg")!

    @Test(arguments: [401, 403, 429]) func aRefusalBeforeAnyPhotoEndsTheHost(status: Int) {
        var hosts = PhotoHosts()
        hosts.answered(url, status: status)
        #expect(hosts.hasRefused(URL(string: "https://IMG.example.com/b.jpg")!))
        #expect(!hosts.hasRefused(URL(string: "https://other.example.com/b.jpg")!))
    }

    @Test func aHostThatServesIsRefusedAtTheThirdForbiddenInARow() {
        var hosts = PhotoHosts()
        hosts.answered(url, status: nil)
        hosts.answered(url, status: 403)
        hosts.answered(url, status: 403)
        #expect(!hosts.hasRefused(url))
        hosts.answered(url, status: nil)
        hosts.answered(url, status: 403)
        hosts.answered(url, status: 403)
        #expect(!hosts.hasRefused(url))
        hosts.answered(url, status: 403)
        #expect(hosts.hasRefused(url))
    }

    @Test(arguments: [401, 429]) func aHostThatServesIsRefusedAtOnceByAPlainRefusal(status: Int) {
        var hosts = PhotoHosts()
        hosts.answered(url, status: nil)
        hosts.answered(url, status: status)
        #expect(hosts.hasRefused(url))
    }

    @Test func aMissingPhotoRefusesNothing() {
        var hosts = PhotoHosts()
        for _ in 0..<5 { hosts.answered(url, status: 404) }
        #expect(!hosts.hasRefused(url))
    }

    /// The pass asks the host once, and judges every product on its text.
    @Test func aPassAsksARefusingHostOnce() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let refusal = StandInTransport.Stub.body(Data(), status: 403)
        let transport = StandInTransport(
            Dictionary(uniqueKeysWithValues: (1...3).map { ("https://img.example.com/S\($0).jpg", refusal) }))
        let recorder = SuggestionIndexPassTests.Recorder()
        let (summary, _) = try await SuggestionIndexPassTests.run(
            SuggestionIndexPassTests.pass(store, judge: recorder.judge(), transport: transport))
        #expect(transport.requests.count == 1)
        #expect(summary.judged == 3)
        #expect(summary.photosFailed == 3)
    }
}
