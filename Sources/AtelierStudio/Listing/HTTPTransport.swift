import Foundation

/// What a transport does with a redirect (decision 916).
public enum RedirectHandling: Sendable, Equatable {
    /// Follows it, to a public address only, dropping `Authorization` when the host changes: what every request did
    /// before plugins, and the default.
    case followPublic
    /// Follows nothing: the 3xx answer comes back with its `location` header, for the caller to judge each hop.
    case report
}

/// One HTTP request: what `HTTPTransport.data(for:)` sends.
public struct HTTPRequest: Sendable, Equatable {
    public var url: URL
    public var method: String
    public var headers: [String: String]
    public var body: Data?
    public var redirects: RedirectHandling
    /// The most bytes the body may hold, refused by the declared length and by the bytes received (`.tooLarge`); `nil`
    /// for no cap.
    public var maximumBytes: Int64?
    /// The longest the request may take, when shorter than the transport's own limits.
    public var timeoutSeconds: Double?

    public init(
        url: URL, method: String = "GET", headers: [String: String] = [:], body: Data? = nil,
        redirects: RedirectHandling = .followPublic, maximumBytes: Int64? = nil, timeoutSeconds: Double? = nil
    ) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.redirects = redirects
        self.maximumBytes = maximumBytes
        self.timeoutSeconds = timeoutSeconds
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

    /// Whether the same request may succeed later: the network or the server failed it, where a file that is missing,
    /// refused or too large stays so (decision 1867).
    public var mayPass: Bool {
        switch self {
        case .unreachable, .timedOut: true
        case .status(let code): code == 408 || code == 429 || (500...599).contains(code)
        case .tooLarge, .canceled: false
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
