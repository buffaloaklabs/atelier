#if os(macOS)
    import AtelierStudio
    import Foundation

    /// The network for the app and the CLI (decision 440): an ephemeral session with no cookies or cache, the browser
    /// identity's user agent and a 60 s request timeout. Downloads stream to a file and stop past the limit, by the
    /// declared length and by the bytes received. No test uses it (`ListingGuardTests`).
    public struct URLSessionTransport: HTTPTransport {
        public static let requestTimeout: TimeInterval = 60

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
            var urlRequest = URLRequest(url: request.url)
            urlRequest.httpMethod = request.method
            urlRequest.httpBody = request.body
            for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
            do {
                let (data, response) = try await session.data(for: urlRequest)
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
            do {
                let (bytes, response) = try await session.bytes(from: url)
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
            } catch {
                try? FileManager.default.removeItem(at: file)
                throw Self.transportError(error)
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
#endif
