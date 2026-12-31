import Foundation

/// A transport that runs a plugin's requests under the host's policy (decision 916), over any other transport: GET
/// only, except that a feed which asks for it (`allowsPost`) may POST a body of at most 64 KiB, and a POST is never
/// followed through a redirect. Every hop (the first request and each redirect) is judged by the `URLGate` and paced,
/// the body capped, and one total deadline covers all hops, not counting the waits for the pacer's turn (decision 1392). Secret headers are dropped when a redirect changes the
/// host, and every failure's text passes through the redactor. The base transport is asked to report redirects, never
/// follow them, so no hop escapes the gate.
public struct PolicedTransport: HTTPTransport {
    private let base: any HTTPTransport
    private let gate: URLGate
    private let pacer: RequestPacer
    private let maxBytes: Int64
    private let timeoutSeconds: Double
    private let redactor: SecretRedactor
    private let secretHeaderNames: Set<String>
    private let clock: @Sendable () -> ContinuousClock.Instant
    private let allowsPost: Bool
    private let hopCheck: (any FetchHopChecking)?

    /// The largest request body a POST may carry.
    public static let maximumBodyBytes = 64 * 1024

    /// `secretHeaderNames` are the headers that carry a secret (any case); they are dropped from a request that
    /// follows a redirect to another host; `"*"` drops every header (a program's, decision 962). `hopCheck` judges each
    /// redirect's target after the gate (a program's `robots.txt` and access rules, decision 1152); the first hop is the
    /// caller's to judge.
    public init(
        base: any HTTPTransport, gate: URLGate, pacer: RequestPacer, limits: (maxBytes: Int64, timeoutSeconds: Double),
        redactor: SecretRedactor, secretHeaderNames: Set<String>, allowsPost: Bool = false,
        hopCheck: (any FetchHopChecking)? = nil,
        clock: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
    ) {
        self.hopCheck = hopCheck
        self.allowsPost = allowsPost
        self.clock = clock
        self.base = base
        self.gate = gate
        self.pacer = pacer
        self.maxBytes = limits.maxBytes
        self.timeoutSeconds = limits.timeoutSeconds
        self.redactor = redactor
        self.secretHeaderNames = Set(secretHeaderNames.map { $0.lowercased() })
    }

    /// GET with `.report`, following up to `PluginCeilings.maximumRedirects` redirects: each hop's `location`, resolved
    /// against the current address, goes through the gate and the pacer.
    public func data(for request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
        let isPost = request.method.uppercased() == "POST"
        if isPost {
            guard allowsPost, let body = request.body, body.count <= Self.maximumBodyBytes else {
                throw .unreachable("a POST is not allowed here, or its body is missing or too large")
            }
        } else {
            guard request.method.uppercased() == "GET", request.body == nil else {
                throw .unreachable("only a GET without a body, or the feed's own POST, is allowed")
            }
        }
        let cap = min(request.maximumBytes ?? maxBytes, maxBytes)
        let timeout = min(request.timeoutSeconds ?? timeoutSeconds, timeoutSeconds)
        var current = request
        let started = clock()
        var paced = Duration.zero
        for hop in 0...PluginCeilings.maximumRedirects {
            if case .refused(let why) = gate.verdict(forFetching: current.url) { throw refusal(why) }
            if hop > 0, let hopCheck, let why = await hopCheck.refusal(forHop: current.url, hop: hop) {
                throw refusal(why)
            }
            let queued = clock()
            do {
                try await pacer.wait()
            } catch {
                throw .canceled
            }
            paced += queued.duration(to: clock())
            // One deadline covers every hop: a hop gets what is left of it. A wait for the pacer's turn is the host's
            // own politeness and does not count, or a pace slower than the deadline would time out every request after
            // the first (decision 1392).
            let elapsed = started.duration(to: clock()) - paced
            let spent = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
            let remaining = timeout - spent
            guard remaining > 0 else { throw .timedOut }
            let response = try await send(
                HTTPRequest(
                    url: current.url, method: isPost ? "POST" : "GET", headers: current.headers,
                    body: current.body, redirects: .report, maximumBytes: cap, timeoutSeconds: remaining))
            guard Self.isRedirect(response.status),
                let location = response.headers.first(where: { $0.key.lowercased() == "location" })?.value
            else {
                try checkSize(response, cap: cap)
                return response
            }
            guard !isPost else { throw .unreachable("the server redirected a POST, which is not followed") }
            guard hop < PluginCeilings.maximumRedirects else {
                throw .unreachable("the server redirected more than \(PluginCeilings.maximumRedirects) times")
            }
            guard let named = URL(string: location, relativeTo: current.url)?.absoluteURL else {
                throw .unreachable("the server redirected to an address that does not read")
            }
            let target = Self.secured(named, from: current.url)
            guard target != current.url else {
                throw .unreachable("the server redirected an address to itself")
            }
            var headers = current.headers
            if HostNames.normalized(target.host ?? "") != HostNames.normalized(current.url.host ?? "") {
                headers =
                    secretHeaderNames.contains("*")
                    ? [:] : headers.filter { !secretHeaderNames.contains($0.key.lowercased()) }
            }
            current = HTTPRequest(url: target, headers: headers)
        }
        throw .unreachable("the server redirected more than \(PluginCeilings.maximumRedirects) times")
    }

    /// For the index pass's photos: the same policy, the body written to `file`; a failure removes `file`.
    public func download(
        _ url: URL, to file: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void
    ) async throws(TransportError) {
        do throws(TransportError) {
            let response = try await data(
                for: HTTPRequest(url: url, maximumBytes: min(maximumBytes, maxBytes), timeoutSeconds: timeoutSeconds))
            guard (200..<300).contains(response.status) else { throw .status(response.status) }
            do {
                try response.body.write(to: file)
            } catch {
                throw .unreachable("the download could not be written")
            }
            progress(1)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    // MARK: Helpers

    private func send(_ request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
        do {
            return try await base.data(for: request)
        } catch {
            throw redacted(error)
        }
    }

    private func checkSize(_ response: HTTPResponse, cap: Int64) throws(TransportError) {
        let declared = response.headers.first { $0.key.lowercased() == "content-length" }.flatMap { Int64($0.value) }
        if Int64(response.body.count) > cap || (declared ?? 0) > cap { throw .tooLarge(limit: cap) }
    }

    private func refusal(_ why: String) -> TransportError {
        .unreachable(redactor.redact("the plugin may not fetch it: \(why)"))
    }

    private func redacted(_ error: TransportError) -> TransportError {
        if case .unreachable(let reason) = error { return .unreachable(redactor.redact(reason)) }
        return error
    }

    /// A redirect's target asked for over `https` when it names plain `http` on the host that sent it, as some servers
    /// do for every address they lack (decision 2147). Any other target is as named, so the gate refuses plain `http`
    /// anywhere else, and nothing is ever sent unencrypted.
    private static func secured(_ target: URL, from current: URL) -> URL {
        guard target.scheme?.lowercased() == "http", current.scheme?.lowercased() == "https",
            HostNames.normalized(target.host ?? "") == HostNames.normalized(current.host ?? ""),
            target.port == nil || target.port == 80,
            var components = URLComponents(url: target, resolvingAgainstBaseURL: false)
        else { return target }
        components.scheme = "https"
        components.port = nil
        return components.url ?? target
    }

    private static func isRedirect(_ status: Int) -> Bool {
        [301, 302, 303, 307, 308].contains(status)
    }
}
