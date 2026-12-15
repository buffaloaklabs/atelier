import Foundation
import Synchronization

/// A made-up network for tests and screenshots (decision 440): each URL string answers with a file or a canned body,
/// every request is recorded, and a URL it was not given fails with `.unreachable("not stubbed")`.
public final class StandInTransport: HTTPTransport {
    /// What one URL answers.
    public enum Stub: Sendable {
        /// The file's bytes, status 200.
        case file(URL)
        /// A body with a status and headers.
        case body(Data, status: Int = 200, headers: [String: String] = [:])
        /// A response that declares `length` bytes and sends filler, for refusing a huge download.
        case declaring(length: Int64)
        case failure(TransportError)
    }

    private let stubs: Mutex<[String: [Stub]]>
    private let log = Mutex<[HTTPRequest]>([])

    /// `stubs` maps a URL's absolute string to its answer; a list answers in turn, its last repeated.
    public init(_ stubs: [String: Stub] = [:]) {
        self.stubs = Mutex(stubs.mapValues { [$0] })
    }

    public init(sequences: [String: [Stub]]) {
        self.stubs = Mutex(sequences)
    }

    /// Every request made, in order; a download is recorded as a GET.
    public var requests: [HTTPRequest] { log.withLock { $0 } }

    public func stub(_ url: String, _ answers: Stub...) {
        stubs.withLock { $0[url] = answers }
    }

    private func answer(_ request: HTTPRequest) throws(TransportError) -> Stub {
        log.withLock { $0.append(request) }
        let stub = stubs.withLock { table -> Stub? in
            guard var list = table[request.url.absoluteString], let first = list.first else { return nil }
            if list.count > 1 {
                list.removeFirst()
                table[request.url.absoluteString] = list
            }
            return first
        }
        guard let stub else { throw .unreachable("not stubbed") }
        return stub
    }

    /// A stand-in answers as the live transport does: a body over `maximumBytes`, or a declared length over it, is
    /// `.tooLarge`. It follows no redirect in either mode; a 3xx stub comes back as it is, for the caller to follow.
    public func data(for request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
        let response: HTTPResponse
        switch try answer(request) {
        case .file(let url):
            guard let data = try? Data(contentsOf: url) else { throw .unreachable("the stand-in file is missing") }
            response = HTTPResponse(status: 200, body: data)
        case .body(let data, let status, let headers):
            response = HTTPResponse(status: status, headers: headers, body: data)
        case .declaring(let length):
            if let limit = request.maximumBytes, length > limit { throw .tooLarge(limit: limit) }
            response = HTTPResponse(status: 200, body: Data(count: Int(min(length, 1024))))
        case .failure(let error): throw error
        }
        if let limit = request.maximumBytes, Int64(response.body.count) > limit { throw .tooLarge(limit: limit) }
        return response
    }

    public func download(
        _ url: URL, to file: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void
    ) async throws(TransportError) {
        let data: Data
        switch try answer(HTTPRequest(url: url)) {
        case .file(let source):
            guard let read = try? Data(contentsOf: source) else { throw .unreachable("the stand-in file is missing") }
            data = read
        case .body(let body, let status, _):
            guard (200..<300).contains(status) else { throw .status(status) }
            data = body
        case .declaring(let length):
            if length > maximumBytes { throw .tooLarge(limit: maximumBytes) }
            data = Data(count: Int(length))
        case .failure(let error): throw error
        }
        guard Int64(data.count) <= maximumBytes else { throw .tooLarge(limit: maximumBytes) }
        do {
            try data.write(to: file)
        } catch {
            throw .unreachable("the download could not be written: \(error.localizedDescription)")
        }
        progress(1)
    }
}
