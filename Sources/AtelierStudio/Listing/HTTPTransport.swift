import Foundation

/// One HTTP request: what `HTTPTransport.data(for:)` sends.
public struct HTTPRequest: Sendable, Equatable {
    public var url: URL
    public var method: String
    public var headers: [String: String]
    public var body: Data?

    public init(url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
    }
}

/// A response's status, headers and body.
public struct HTTPResponse: Sendable, Equatable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data) {
        self.status = status
        self.headers = headers
        self.body = body
    }
}

/// Why a request or download failed.
public enum TransportError: Error, Sendable, Equatable, CustomStringConvertible {
    case status(Int)
    case tooLarge(limit: Int64)
    case unreachable(String)
    case timedOut
    case canceled

    public var description: String {
        switch self {
        case .status(let code): "The server answered with status \(code)."
        case .tooLarge(let limit):
            "The file is larger than \(ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)), so it was not downloaded."
        case .unreachable(let reason): "The server could not be reached: \(reason)"
        case .timedOut: "The server took too long to answer."
        case .canceled: "The download was canceled."
        }
    }
}

/// The network, behind a seam: `URLSessionTransport` in the app and the CLI, `StandInTransport` in every test and
/// screenshot (decision 440).
public protocol HTTPTransport: Sendable {
    /// The response to `request`, whatever its status.
    func data(for request: HTTPRequest) async throws(TransportError) -> HTTPResponse
    /// Downloads `url` to `file`, refusing anything over `maximumBytes` by its declared length and by the bytes
    /// received; `progress` is the fraction received when the length is known. A status other than 2xx is an error.
    func download(
        _ url: URL, to file: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void
    ) async throws(TransportError)
}
