import AtelierCore
import Foundation

/// What one run of a program made (decisions 961 and 966): the products and deletes that passed the host's checks, what
/// it skipped and why, and whether the program ended the way a complete run ends.
public struct ProgramOutcome: Sendable, Equatable {
    public var products: [CatalogProduct] = []
    public var deletes: [String] = []
    /// One line per skipped product, refused field, program `problem` and line of standard error, free of secrets.
    public var problems: [String] = []
    /// The `product` and `delete` messages read, valid or not.
    public var rows = 0
    public var invalidRows = 0
    /// Whether the run ended at `maxRecords` or `--limit`.
    public var stoppedAtMaximum = false
    /// Whether the program said `done` with `complete: true`, its counts agreed, no fatal error came, and it exited 0 after
    /// `shutdown`.
    public var reachedEnd = false
    /// Why the run ended before `done`, redacted; `nil` when the program said `done`.
    public var failure: String?
    /// A `check` reply: whether the program is ready, and what it said.
    public var checked: (ok: Bool, message: String?)?
    /// Whether a `check` run found the program offers no `check` (decision 967).
    public var checkNotOffered = false
    /// The responses and refusals the host sent the program.
    public var fetches = 0
    /// The program's last `state` cursor, which the runner keeps for the next run of a pass (decision 1151).
    public var state: String?
    /// The whole conversation, `> ` for the host's lines and `< ` for the program's, when the session was asked to record
    /// it (decision 967).
    public var transcript: [String] = []

    public static func == (lhs: ProgramOutcome, rhs: ProgramOutcome) -> Bool {
        lhs.products == rhs.products && lhs.deletes == rhs.deletes && lhs.problems == rhs.problems
            && lhs.rows == rhs.rows && lhs.invalidRows == rhs.invalidRows
            && lhs.stoppedAtMaximum == rhs.stoppedAtMaximum && lhs.checkNotOffered == rhs.checkNotOffered
            && lhs.reachedEnd == rhs.reachedEnd
            && lhs.failure == rhs.failure && lhs.checked?.ok == rhs.checked?.ok
            && lhs.checked?.message == rhs.checked?.message && lhs.fetches == rhs.fetches && lhs.state == rhs.state
            && lhs.transcript == rhs.transcript
    }

    /// Adds a problem line, up to `maximumProblems`; a program that sends a million bad products does not make a million lines.
    mutating func note(_ text: String) {
        if problems.count < Self.maximumProblems { problems.append(PlainText.oneLine(text)) }
    }

    static let maximumProblems = 1_000

    /// The outcome as the translation result the runner writes a snapshot from.
    public var translation: TranslationResult {
        var result = TranslationResult(
            products: products, problems: problems, rows: rows, invalidRows: invalidRows,
            stoppedAtMaximum: stoppedAtMaximum, reachedEnd: reachedEnd, deletes: deletes)
        result.deleteOverflow = false
        return result
    }
}

/// One run of one program (decisions 961 to 963 and 966): the handshake, the request, the program's fetches done by the
/// host through the one policed transport, its products checked, and its end. It starts no process itself: the seam
/// `PluginProgramHosting` does, and every wait takes its length from the seam's `nextEvent`, so a test controls time.
public struct ProgramSession: Sendable {
    public enum Mode: Sendable, Equatable {
        /// `state` is the cursor handed back from the last run of a pass under way (decision 1151).
        case read(limit: Int?, offline: Bool, state: String? = nil)
        case check
    }

    private let manifest: PluginManifest
    private let program: PluginProgram
    private let settings: ResolvedSettings
    private let host: any PluginProgramHosting
    private let launch: ProgramLaunch
    private let transport: any HTTPTransport
    private let gate: URLGate
    private let redactor: SecretRedactor
    private let expectedHeader: CatalogHeader
    private let fetchedAt: Date
    private let maxRecords: Int
    private let responseCap: Int
    private let totalSeconds: Double
    private let elapsed: @Sendable () -> Double
    private let record: Bool
    private let policy: ProgramFetchPolicy

    /// `elapsed` is seconds on a monotonic clock; `expectedHeader` is the host's own header, which a program's `header`
    /// message must agree with. `policy` judges each fetch's first hop (`robots.txt` and the terms' access, decisions
    /// 1152 and 1153); `transport` should judge its redirects by the same policy.
    public init(
        manifest: PluginManifest, settings: ResolvedSettings, host: any PluginProgramHosting, launch: ProgramLaunch,
        transport: any HTTPTransport, policy: ProgramFetchPolicy, redactor: SecretRedactor,
        expectedHeader: CatalogHeader, fetchedAt: Date, maxRecords: Int, record: Bool = false,
        elapsed: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.record = record
        self.policy = policy
        self.manifest = manifest
        self.program = manifest.program ?? PluginProgram(executable: "")
        self.settings = settings
        self.host = host
        self.launch = launch
        self.transport = transport
        self.gate = URLGate(hosts: manifest.network.hosts)
        self.redactor = redactor
        self.expectedHeader = expectedHeader
        self.fetchedAt = fetchedAt
        self.maxRecords = maxRecords
        // The manifest's own response limit, under the host's ceiling for a program (decision 1150).
        self.responseCap = Int(
            min(
                PluginManifestValidator.effectiveLimits(manifest.network).maxBytes,
                Int64(PluginCeilings.programResponseBytes)))
        self.totalSeconds = min(
            Double(manifest.program?.maxRunSeconds ?? Int(PluginCeilings.maxRunSeconds)), PluginCeilings.maxRunSeconds)
        self.elapsed = elapsed
    }

    // MARK: The run

    public func run(_ mode: Mode) async -> ProgramOutcome {
        var outcome = ProgramOutcome()
        let process: any ProgramProcess
        do { process = try await host.launch(launch) } catch {
            outcome.failure = redactor.redact(error.description)
            return outcome
        }
        let started = elapsed()
        var failure: String?
        var sawDone = false
        var doneComplete = false
        var seenItems: Set<String> = []
        let requestID = 1
        let isCheck = mode == .check
        let limit: Int = {
            if case .read(let limit, _, _) = mode, let limit { return min(limit, maxRecords) }
            return maxRecords
        }()

        func fail(_ text: String) { if failure == nil { failure = PlainText.oneLine(redactor.redact(text)) } }
        var transcript: [String] = []
        var writeFailed = false
        var replyBytes = 0
        var noise = 0
        /// A write the program must take within the run's own timers: what is left of the run, and the silence limit.
        func send(_ line: Data) async -> Bool {
            if record {
                transcript.append("> " + String(decoding: line, as: UTF8.self).trimmingCharacters(in: .newlines))
            }
            let left = totalSeconds - (elapsed() - started)
            guard left > 0 else {
                writeFailed = true
                return false
            }
            let sent = await process.write(
                line, within: min(isCheck ? PluginCeilings.checkSeconds : PluginCeilings.silenceSeconds, left),
                ignoringCancellation: false)
            if !sent { writeFailed = true }
            return sent
        }

        // The handshake.
        if await !send(HostMessage.hello.encoded()) {
            fail("the program closed its input before it said hello")
        } else {
            switch await receive(process, within: PluginCeilings.helloSeconds, started: started, requestID: nil) {
            case .message(.hello(let version, let format, let id, let programVersion, let capabilities), let raw):
                if record { transcript.append("< " + String(decoding: raw, as: UTF8.self)) }
                if version != ProgramProtocol.version || format != ProgramProtocol.formatVersion {
                    fail(
                        "the program speaks protocol \(version) and format \(format); this build speaks \(ProgramProtocol.version) and \(ProgramProtocol.formatVersion)"
                    )
                } else if id != manifest.id {
                    fail("the program says it is \(clip(id)), not \(manifest.id)")
                } else if programVersion != manifest.version {
                    fail("the program says version \(clip(programVersion)); its manifest says \(manifest.version)")
                } else if !capabilities.contains(isCheck ? "check" : "read") {
                    if isCheck {
                        outcome.checkNotOffered = true
                    } else {
                        fail("the program cannot read")
                    }
                }
            case .message: fail("the program's first message was not hello")
            case .failure(let why): fail(why)
            }
        }

        // The request.
        if failure == nil, !outcome.checkNotOffered {
            let names = settingValues()
            let request: HostMessage
            switch mode {
            case .check: request = .check(id: requestID, settings: names)
            case .read(let limit, let offline, let state):
                request = .read(id: requestID, settings: names, state: state, limit: limit, offline: offline)
            }
            if await !send(request.encoded()) { fail("the program closed its input") }
        }

        // The conversation.
        var stoppedEarly = false
        if outcome.checkNotOffered { sawDone = true }
        loop: while failure == nil, !sawDone, !stoppedEarly {
            let wait = isCheck ? PluginCeilings.checkSeconds : PluginCeilings.silenceSeconds
            switch await receive(process, within: wait, started: started, requestID: requestID) {
            case .failure(let why):
                fail(why)
            case .message(let message, let raw):
                if record { transcript.append("< " + String(decoding: raw, as: UTF8.self)) }
                switch message {
                case .hello: fail("the program said hello twice")
                case .check(let ok, let text):
                    guard isCheck, outcome.checked == nil else {
                        fail("the program sent a check reply nobody asked for")
                        break
                    }
                    outcome.checked = (ok, text.map { PlainText.oneLine(redactor.redact($0)) })
                    sawDone = true
                    doneComplete = true
                case .fetch(let id, let method, let url, let headers, let body):
                    if outcome.fetches >= PluginCeilings.programMaxFetches
                        || replyBytes >= PluginCeilings.programMaxResponseBytes
                    {
                        outcome.stoppedAtMaximum = true
                        stoppedEarly = true
                        outcome.note(
                            "The run stopped: the program asked for more than the host sends one program in a run.")
                        break
                    }
                    let reply = await answer(
                        fetch: id, method: method, url: url, headers: headers, body: body)
                    replyBytes += reply.count
                    outcome.fetches += 1
                    if await !send(reply) { fail("the program closed its input while a fetch was open") }
                case .header(let source, let termsVersion, let terms):
                    if let why = headerDifference(source: source, termsVersion: termsVersion, terms: terms) {
                        fail("the program's header differs from the manifest's: \(why)")
                    }
                case .product(let line):
                    guard !isCheck else {
                        fail("a check run sent a product")
                        break
                    }
                    outcome.rows += 1
                    if outcome.rows > limit {
                        outcome.rows -= 1
                        outcome.stoppedAtMaximum = true
                        stoppedEarly = true
                        break
                    }
                    accept(line: line, into: &outcome, seen: &seenItems)
                case .delete(let itemID):
                    guard !isCheck else {
                        fail("a check run sent a delete")
                        break
                    }
                    outcome.rows += 1
                    if outcome.rows > limit {
                        outcome.rows -= 1
                        outcome.stoppedAtMaximum = true
                        stoppedEarly = true
                        break
                    }
                    if seenItems.insert(itemID).inserted {
                        outcome.deletes.append(itemID)
                    } else {
                        outcome.invalidRows += 1
                        outcome.note(
                            "Record \(outcome.rows): the item \(clip(itemID)) is listed twice; skipped.")
                    }
                case .state(let cursor):
                    noise += 1
                    outcome.state = cursor
                case .progress: noise += 1
                case .problem(let text):
                    noise += 1
                    outcome.note("The program: \(redactor.redact(text))")
                case .error(_, let text, let fatal):
                    noise += 1
                    outcome.note("The program: \(redactor.redact(text))")
                    if fatal { fail("the program reported a fatal error: \(text)") }
                case .done(let count, let complete, let fetches):
                    guard !isCheck else {
                        fail("a check run said done")
                        break
                    }
                    sawDone = true
                    if count != outcome.rows {
                        outcome.note(
                            "The program counted \(count) \(count == 1 ? "record" : "records"); the host read \(outcome.rows)."
                        )
                    } else if fetches != outcome.fetches {
                        outcome.note(
                            "The program counted \(fetches) \(fetches == 1 ? "response" : "responses"); the host sent "
                                + "\(outcome.fetches).")
                    } else {
                        doneComplete = complete
                    }
                }
            }
            if noise > PluginCeilings.programMaxNoiseMessages {
                fail(
                    "the program sent more than \(PluginCeilings.programMaxNoiseMessages) progress, problem, state and error messages"
                )
            }
            if Task.isCancelled, failure == nil { fail("the run was canceled") }
        }

        // The end: a polite request, then the signals.
        let polite: HostMessage = (sawDone && failure == nil) ? .shutdown : .cancel
        if !writeFailed {
            // The last line has a deadline of its own and ignores a cancel, so an interrupted run still says `cancel`.
            if record {
                transcript.append(
                    "> " + String(decoding: polite.encoded(), as: UTF8.self).trimmingCharacters(in: .newlines))
            }
            let sent = await process.write(
                polite.encoded(), within: PluginCeilings.politeWriteSeconds, ignoringCancellation: true)
            if !sent { writeFailed = true }
        }
        if sawDone, failure == nil, !writeFailed {
            // After `done` the program says nothing more: a second message, `done` or not, fails the run.
            drain: while true {
                switch await process.nextEvent(within: PluginCeilings.cancelGraceSeconds) {
                case .line:
                    fail("the program sent a message after done")
                    break drain
                case .lineTooLong, .overflow:
                    fail("the program wrote more after done than the host reads")
                    break drain
                case .closed, .silent: break drain
                }
            }
        }
        let exit = await finish(process)
        if let exit {
            for line in standardErrorLines(exit.standardError) {
                outcome.note("The program's standard error: \(line)")
            }
            if let hit = exit.limitHit { fail("the program passed its \(hit.rawValue) limit and was ended") }
        }
        let exitedCleanly = exit?.exitedCleanly ?? false
        if failure == nil, sawDone, !exitedCleanly {
            if exit?.signal != nil {
                outcome.note("The program did not exit after shutdown and had to be ended.")
            } else {
                outcome.note(
                    "The program exited with status \(exit?.status.map(String.init) ?? "none") after done.")
            }
        }
        outcome.failure = failure
        if record { outcome.transcript = transcript }
        outcome.reachedEnd = failure == nil && sawDone && doneComplete && exitedCleanly && !isCheck && !stoppedEarly
        return outcome
    }

    // MARK: Reading

    private enum Received {
        case message(ProgramMessage, Data)
        case failure(String)
    }

    private func receive(
        _ process: any ProgramProcess, within seconds: Double, started: Double, requestID: Int?
    ) async -> Received {
        let remaining = totalSeconds - (elapsed() - started)
        guard remaining > 0 else { return .failure("the program ran longer than \(Int(totalSeconds)) seconds") }
        let wait = min(seconds, remaining)
        switch await process.nextEvent(within: wait) {
        case .silent:
            if Task.isCancelled { return .failure("the run was canceled") }
            if remaining <= seconds { return .failure("the program ran longer than \(Int(totalSeconds)) seconds") }
            return .failure("the program said nothing for \(Int(seconds)) seconds")
        case .closed: return .failure("the program ended its output without saying done")
        case .lineTooLong: return .failure("the program wrote a line longer than \(ProgramProtocol.maximumLine) bytes")
        case .overflow:
            return .failure("the program wrote more than the host holds unread, and was ended")
        case .line(let data):
            do {
                return .message(try ProgramMessage.parse(data, requestID: requestID), data)
            } catch {
                return .failure("the program broke the protocol: \(error.description)")
            }
        }
    }

    /// The program's end: it gets `cancelGraceSeconds` to exit alone, then SIGTERM and the same again, then SIGKILL.
    private func finish(_ process: any ProgramProcess) async -> ProgramExit? {
        if let exit = await process.waitForExit(within: PluginCeilings.cancelGraceSeconds) { return exit }
        process.terminate()
        if let exit = await process.waitForExit(within: PluginCeilings.cancelGraceSeconds) { return exit }
        process.kill()
        return await process.waitForExit(within: PluginCeilings.cancelGraceSeconds)
    }

    // MARK: Checks

    private func settingValues() -> [String: HostMessage.SettingValue] {
        var values: [String: HostMessage.SettingValue] = [:]
        for setting in manifest.settings {
            let value = settings.values[setting.key] ?? ""
            values[setting.key] = setting.secret ? .secret(isSet: !value.isEmpty) : .text(value)
        }
        return values
    }

    private func headerDifference(source: String?, termsVersion: String?, terms: CatalogTerms?) -> String? {
        if let source, source != expectedHeader.source { return "source" }
        if let termsVersion, termsVersion != expectedHeader.termsVersion { return "termsVersion" }
        if let terms, terms != expectedHeader.terms { return "terms" }
        return nil
    }

    private func clip(_ text: String) -> String {
        String(
            text.unicodeScalars.filter { $0.isASCII && $0.value >= 32 && $0.value < 127 }.prefix(60).map(Character.init)
        )
    }

    private func standardErrorLines(_ data: Data) -> [String] {
        let text = String(decoding: data.prefix(PluginCeilings.programErrorBytes), as: UTF8.self)
        return text.split(whereSeparator: \.isNewline).prefix(PluginCeilings.programErrorLines).map {
            redactor.redact(
                String($0.unicodeScalars.filter { $0.value >= 32 && $0.value != 127 }.map(Character.init).prefix(300)))
        }
    }

    // MARK: Products

    private func accept(line: Data, into outcome: inout ProgramOutcome, seen: inout Set<String>) {
        let name = "Record \(outcome.rows)"
        guard var object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else {
            outcome.invalidRows += 1
            outcome.note("\(name): the product does not read; skipped.")
            return
        }
        if let source = object["source"] as? String, source != manifest.id {
            outcome.note("\(name): the product names the source \(clip(source)); forced to \(manifest.id).")
        }
        object["source"] = manifest.id
        guard let forced = try? JSONSerialization.data(withJSONObject: object) else {
            outcome.invalidRows += 1
            outcome.note("\(name): the product does not write; skipped.")
            return
        }
        var product: CatalogProduct
        switch CatalogReader.readProduct(forced) {
        case .failure(let refusal):
            outcome.invalidRows += 1
            outcome.note("\(name): \(redactor.redact(refusal.reason))")
            return
        case .success(let read): product = read
        }
        guard seen.insert(product.itemID).inserted else {
            outcome.invalidRows += 1
            outcome.note("\(name): the item \(clip(product.itemID)) is listed twice; the first is kept.")
            return
        }
        guard let page = URL(string: product.pageURL), case .allowed = URLGate.verdict(forLink: page) else {
            outcome.invalidRows += 1
            outcome.note("\(name): the page link is not a public https address; skipped.")
            return
        }
        if let text = product.affiliateURL,
            !((URL(string: text)).map { URLGate.verdict(forLink: $0).isAllowed } ?? false)
        {
            product.affiliateURL = nil
            outcome.note("\(name): the affiliate link is not usable; dropped.")
        }
        func allowed(_ media: [CatalogMedia], _ what: String) -> [CatalogMedia] {
            media.filter { item in
                guard let url = URL(string: item.url), case .allowed = gate.verdict(forMedia: url) else {
                    outcome.note("\(name): a \(what) address is refused; dropped.")
                    return false
                }
                return true
            }
        }
        product.photos = allowed(product.photos, "photo")
        product.models = allowed(product.models, "model")
        product.offers = product.offers.map {
            var offer = $0
            offer.seenAt = fetchedAt
            return offer
        }
        outcome.products.append(product)
    }

    // MARK: Fetching for the program

    private func answer(
        fetch id: String, method: String, url: String, headers: [String: String], body: String?
    ) async -> Data {
        func refused(_ why: String) -> Data {
            HostMessage.fetchError(id: id, kind: .refused, message: redactor.redact(why)).encoded()
        }
        let verb = method.uppercased()
        guard verb == "GET" || (verb == "POST" && program.allowsPost) else {
            return refused("\(clip(method)) is not allowed for this plugin")
        }
        if verb == "GET", body != nil { return refused("a GET carries no body") }
        if let body, body.utf8.count > PolicedTransport.maximumBodyBytes { return refused("the body is too large") }
        guard let address = URL(string: settings.substitute(url: url)) else {
            return refused("the address does not read")
        }
        if case .refused(let why) = gate.verdict(forFetching: address) { return refused(why) }
        if let why = await policy.refusal(forHop: address, hop: 0) { return refused(why) }
        var filled: [String: String] = [:]
        for (name, value) in headers {
            let lower = name.lowercased()
            guard !name.isEmpty, name.utf8.allSatisfy({ $0.isASCIIAlphanumeric || $0 == 45 }),
                !PluginManifestValidator.forbiddenHeaders.contains(lower)
            else { return refused("the header \(clip(name)) is not allowed") }
            let text = settings.substitute(header: value)
            if text.contains(where: { $0 == "\n" || $0 == "\r" }) { return refused("a header holds a line break") }
            filled[name] = text
        }
        let bodyData = body.map { Data(settings.substitute(header: $0).utf8) }
        let request = HTTPRequest(
            url: address, method: verb, headers: filled, body: bodyData, redirects: .report,
            maximumBytes: Int64(responseCap), timeoutSeconds: nil)
        let response: HTTPResponse
        do {
            response = try await transport.data(for: request)
        } catch {
            let kind: HostMessage.FetchErrorKind
            switch error {
            case .tooLarge: kind = .tooLarge
            case .timedOut: kind = .timedOut
            case .canceled: kind = .canceled
            case .status, .unreachable:
                if case .unreachable(let text) = error, text.hasPrefix("the plugin may not fetch it") {
                    kind = .refused
                } else {
                    kind = .unreachable
                }
            }
            return HostMessage.fetchError(id: id, kind: kind, message: redactor.redact(error.description)).encoded()
        }
        guard response.body.count <= responseCap else {
            return HostMessage.fetchError(
                id: id, kind: .tooLarge, message: "the response is larger than \(responseCap) bytes"
            ).encoded()
        }
        // What the answer says of `robots.txt` and, under feed access, the addresses it gives, from what the server sent.
        policy.learn(from: response, for: address)
        var headersOut = response.headers.mapValues { redactor.redact($0) }
        headersOut = headersOut.filter { !redactor.contains($0.key) }
        // Redacted as bytes, so a body that is not UTF-8 (an error page in Latin-1) leaks no key either (decision 970).
        let bodyOut = redactor.redact(response.body)
        let line = HostMessage.response(id: id, status: response.status, headers: headersOut, body: bodyOut).encoded()
        if line.count > ProgramProtocol.maximumHostLine {
            return HostMessage.fetchError(id: id, kind: .tooLarge, message: "the response does not fit in one line")
                .encoded()
        }
        return line
    }
}
