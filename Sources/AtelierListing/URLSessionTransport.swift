#if os(macOS)
    import AtelierStudio
    import Foundation
    import Synchronization

    /// The network for the app and the CLI (decision 440): an ephemeral session with no cookies or cache, the browser
    /// identity's user agent and a 60 s request timeout. Downloads stream to a file and stop past the limit, by the
    /// declared length and by the bytes received. Only public addresses are fetched, a redirect included, and a
    /// redirect to another host drops the `Authorization` header; a request ends after 2 minutes and a download after
    /// 10 whatever the server sends (decision 459). No test uses it (`ListingGuardTests`).
    public struct URLSessionTransport: HTTPTransport {
        public static let requestTimeout: TimeInterval = 60
        /// The longest a request may take in all.
        public static let requestLimit: Duration = .seconds(120)
        /// The longest a download may take in all.
        public static let downloadLimit: Duration = .seconds(600)

        private let session: URLSession

        public init() {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.timeoutIntervalForRequest = Self.requestTimeout
            configuration.httpAdditionalHeaders = ["User-Agent": BrowserIdentity.userAgent]
            session = URLSession(configuration: configuration)
        }

        public func data(for request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
            guard PublicAddress.isAllowed(request.url) else { throw .unreachable(Self.notPublic) }
            let guardian = RedirectGuard()
            var urlRequest = URLRequest(url: request.url)
            urlRequest.httpMethod = request.method
            urlRequest.httpBody = request.body
            for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
            do {
                let (data, response) = try await Self.limited(Self.requestLimit) { [session, urlRequest] in
                    try await session.data(for: urlRequest, delegate: guardian)
                }
                if guardian.refused { throw TransportError.unreachable(Self.notPublic) }
                guard let http = response as? HTTPURLResponse else {
                    throw TransportError.unreachable("no HTTP answer")
                }
                var headers: [String: String] = [:]
                for (name, value) in http.allHeaderFields {
                    if let name = name as? String, let value = value as? String { headers[name.lowercased()] = value }
                }
                return HTTPResponse(status: http.statusCode, headers: headers, body: data)
            } catch {
                throw Self.transportError(error)
            }
        }

        public func download(
            _ url: URL, to file: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void
        ) async throws(TransportError) {
            guard PublicAddress.isAllowed(url) else { throw .unreachable(Self.notPublic) }
            do {
                try await Self.limited(Self.downloadLimit) { [session] in
                    try await Self.stream(
                        url, session: session, to: file, maximumBytes: maximumBytes, progress: progress)
                }
            } catch {
                try? FileManager.default.removeItem(at: file)
                throw Self.transportError(error)
            }
        }

        private static let notPublic = "it is not a public web address"

        /// `body`'s result, or `.timedOut` once `limit` passes, whatever `body` is waiting on.
        private static func limited<Value: Sendable>(
            _ limit: Duration, _ body: @escaping @Sendable () async throws -> Value
        ) async throws -> Value {
            try await withThrowingTaskGroup(of: Value.self) { group in
                group.addTask { try await body() }
                group.addTask {
                    try await Task.sleep(for: limit)
                    throw TransportError.timedOut
                }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw TransportError.timedOut }
                return first
            }
        }

        private static func stream(
            _ url: URL, session: URLSession, to file: URL, maximumBytes: Int64,
            progress: @escaping @Sendable (Double) -> Void
        ) async throws {
            do {
                let guardian = RedirectGuard()
                let (bytes, response) = try await session.bytes(from: url, delegate: guardian)
                if guardian.refused { throw TransportError.unreachable(Self.notPublic) }
                guard let http = response as? HTTPURLResponse else {
                    throw TransportError.unreachable("no HTTP answer")
                }
                guard (200..<300).contains(http.statusCode) else { throw TransportError.status(http.statusCode) }
                let expected = http.expectedContentLength
                if expected > maximumBytes { throw TransportError.tooLarge(limit: maximumBytes) }
                FileManager.default.createFile(atPath: file.path, contents: nil)
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                var buffer = Data()
                buffer.reserveCapacity(1 << 20)
                var received: Int64 = 0
                var reported = 0.0
                for try await byte in bytes {
                    buffer.append(byte)
                    if buffer.count >= 1 << 20 {
                        received += Int64(buffer.count)
                        if received > maximumBytes { throw TransportError.tooLarge(limit: maximumBytes) }
                        try handle.write(contentsOf: buffer)
                        buffer.removeAll(keepingCapacity: true)
                        try Task.checkCancellation()
                        if expected > 0 {
                            let fraction = Double(received) / Double(expected)
                            if fraction - reported >= 0.01 {
                                reported = fraction
                                progress(min(1, fraction))
                            }
                        }
                    }
                }
                received += Int64(buffer.count)
                if received > maximumBytes { throw TransportError.tooLarge(limit: maximumBytes) }
                try handle.write(contentsOf: buffer)
                progress(1)
            }
        }

        static func transportError(_ error: any Error) -> TransportError {
            if let error = error as? TransportError { return error }
            if error is CancellationError { return .canceled }
            if let error = error as? URLError {
                switch error.code {
                case .timedOut: return .timedOut
                case .cancelled: return .canceled
                default: return .unreachable(error.localizedDescription)
                }
            }
            return .unreachable(error.localizedDescription)
        }
    }

    /// Refuses a redirect to an address that is not public, and drops `Authorization` from one to another host.
    final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
        private let refusal = Mutex(false)

        var refused: Bool { refusal.withLock { $0 } }

        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            guard let target = request.url, Self.allows(target) else {
                refusal.withLock { $0 = true }
                return nil
            }
            var next = request
            if target.host?.lowercased() != task.originalRequest?.url?.host?.lowercased() {
                next.setValue(nil, forHTTPHeaderField: "Authorization")
            }
            return next
        }

        static func allows(_ url: URL) -> Bool { PublicAddress.isAllowed(url) }
    }
#endif
