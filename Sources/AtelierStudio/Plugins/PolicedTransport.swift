import Foundation

/// A transport that runs a plugin's requests under the host's policy (decision 916), over any other transport: GET
/// only, every hop (the first request and each redirect) judged by the `URLGate` and paced, the body and time capped,
/// secret headers dropped when a redirect changes the host, and every failure's text passed through the redactor. The
/// base transport is asked to report redirects, never follow them, so no hop escapes the gate.
public struct PolicedTransport: HTTPTransport {
    private let base: any HTTPTransport
    private let gate: URLGate
    private let pacer: RequestPacer
    private let maxBytes: Int64
    private let timeoutSeconds: Double
    private let redactor: SecretRedactor
    private let secretHeaderNames: Set<String>

    /// `secretHeaderNames` are the headers that carry a secret (any case); they are dropped from a request that
    /// follows a redirect to another host.
    public init(
        base: any HTTPTransport, gate: URLGate, pacer: RequestPacer, limits: (maxBytes: Int64, timeoutSeconds: Double),
        redactor: SecretRedactor, secretHeaderNames: Set<String>
    ) {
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
        guard request.method.uppercased() == "GET", request.body == nil else {
            throw .unreachable("only a GET without a body is allowed")
        }
        let cap = min(request.maximumBytes ?? maxBytes, maxBytes)
        let timeout = min(request.timeoutSeconds ?? timeoutSeconds, timeoutSeconds)
        var current = request
        for hop in 0...PluginCeilings.maximumRedirects {
            if case .refused(let why) = gate.verdict(forFetching: current.url) { throw refusal(why) }
            do {
                try await pacer.wait()
            } catch {
                throw .canceled
            }
            let response = try await send(
                HTTPRequest(
                    url: current.url, headers: current.headers, redirects: .report, maximumBytes: cap,
                    timeoutSeconds: timeout))
            guard Self.isRedirect(response.status),
                let location = response.headers.first(where: { $0.key.lowercased() == "location" })?.value
            else {
                try checkSize(response, cap: cap)
                return response
            }
            guard hop < PluginCeilings.maximumRedirects else {
                throw .unreachable("the server redirected more than \(PluginCeilings.maximumRedirects) times")
            }
            guard let target = URL(string: location, relativeTo: current.url)?.absoluteURL else {
                throw .unreachable("the server redirected to an address that does not read")
            }
            var headers = current.headers
            if HostNames.normalized(target.host ?? "") != HostNames.normalized(current.url.host ?? "") {
                headers = headers.filter { !secretHeaderNames.contains($0.key.lowercased()) }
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

    private static func isRedirect(_ status: Int) -> Bool {
        [301, 302, 303, 307, 308].contains(status)
    }
}
