import AtelierStudio
import Foundation
import Testing

/// The made-up network every test uses (decision 440).
struct StandInTransportTests {
    @Test func unstubbedRequestFails() async {
        let transport = StandInTransport()
        let url = URL(string: "https://nowhere.example.com/x")!
        await #expect(throws: TransportError.unreachable("not stubbed")) {
            try await transport.data(for: HTTPRequest(url: url))
        }
        #expect(transport.requests.map(\.url) == [url])
    }

    @Test func sequencesAnswerInTurn() async throws {
        let url = "https://api.example.com/task"
        let transport = StandInTransport(sequences: [
            url: [.body(Data("one".utf8)), .body(Data("two".utf8), status: 202)]
        ])
        let request = HTTPRequest(url: URL(string: url)!)
        #expect(try await transport.data(for: request).body == Data("one".utf8))
        #expect(try await transport.data(for: request).status == 202)
        #expect(try await transport.data(for: request).body == Data("two".utf8))
    }
}
