#if os(macOS)
    import AtelierStudio
    import Foundation
    import Synchronization

    /// The network for the app and the CLI (decision 440): an ephemeral session with no cookies or cache, the browser
    /// identity's user agent and a 60 s request timeout. Downloads stream to a file and stop past the limit, by the
    /// declared length and by the bytes received. Only public addresses are fetched, a redirect included, and a
    /// redirect to another host drops the `Authorization` header; a request ends after 2 minutes and a download after
    /// 10 whatever the server sends (decision 459). A request may also ask to have redirects reported, not followed, to
    /// cap its body and to end sooner (decision 916): the plugin host judges each hop itself. No test uses it
    /// (`ListingGuardTests`).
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
            let guardian = RedirectGuard(mode: request.redirects)
            var urlRequest = URLRequest(url: request.url)
            urlRequest.httpMethod = request.method
            urlRequest.httpBody = request.body
            for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
            var limit = Self.requestLimit
            if let seconds = request.timeoutSeconds, seconds > 0, seconds.isFinite {
                limit = min(limit, .seconds(seconds))
                urlRequest.timeoutInterval = min(Self.requestTimeout, seconds)
            }
            do {
                let (data, response): (Data, URLResponse)
                if let cap = request.maximumBytes {
                    (data, response) = try await Self.limited(limit) { [session, urlRequest] in
                        try await Self.capped(urlRequest, session: session, delegate: guardian, maximumBytes: cap)
                    }
                } else {
                    (data, response) = try await Self.limited(limit) { [session, urlRequest] in
                        try await session.data(for: urlRequest, delegate: guardian)
                    }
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

        /// The body of `request` read up to `maximumBytes`: refused by the declared length before reading, and by the
        /// bytes received while reading.
        private static func capped(
            _ request: URLRequest, session: URLSession, delegate: RedirectGuard, maximumBytes: Int64
        ) async throws -> (Data, URLResponse) {
            let (bytes, response) = try await session.bytes(for: request, delegate: delegate)
            if response.expectedContentLength > maximumBytes { throw TransportError.tooLarge(limit: maximumBytes) }
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if Int64(body.count) > maximumBytes { throw TransportError.tooLarge(limit: maximumBytes) }
                if body.count % (1 << 20) == 0 { try Task.checkCancellation() }
            }
            return (body, response)
        }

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

    /// What a transport does with one redirect.
    enum RedirectDecision: Equatable {
        case follow
        case followDroppingAuthorization
        /// Ends the request at the redirect: with `refused`, as an error; without, the 3xx answer is the result.
        case stop(refused: Bool)

        /// The pure rule: `.report` stops at every redirect and returns it; `.followPublic` follows a public `target`,
        /// dropping `Authorization` when its host differs from `original`'s, and refuses any other.
        static func decide(mode: RedirectHandling, target: URL, original: URL) -> RedirectDecision {
            switch mode {
            case .report: return .stop(refused: false)
            case .followPublic:
                guard PublicAddress.isAllowed(target) else { return .stop(refused: true) }
                return target.host?.lowercased() == original.host?.lowercased()
                    ? .follow : .followDroppingAuthorization
            }
        }
    }

    /// Applies `RedirectDecision` to each redirect of a task.
    final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
        private let refusal = Mutex(false)
        private let mode: RedirectHandling

        init(mode: RedirectHandling = .followPublic) {
            self.mode = mode
        }

        var refused: Bool { refusal.withLock { $0 } }

        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            guard let target = request.url, let original = task.originalRequest?.url else {
                refusal.withLock { $0 = true }
                return nil
            }
            switch RedirectDecision.decide(mode: mode, target: target, original: original) {
            case .follow:
                return request
            case .followDroppingAuthorization:
                var next = request
                next.setValue(nil, forHTTPHeaderField: "Authorization")
                return next
            case .stop(let refused):
                if refused { refusal.withLock { $0 = true } }
                return nil
            }
        }
    }
#endif
