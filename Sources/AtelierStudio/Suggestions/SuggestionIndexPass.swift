import AtelierCore
import Foundation

/// What one pass did.
public struct SuggestionPassSummary: Sendable, Equatable {
    public var status: SuggestionPassStatus
    /// Calls made, judging and proposing kinds.
    public var calls: Int
    public var judged: Int
    /// Of `judged`, those each judge made, by model name (decision 1180).
    public var judgedBy: [String: Int] = [:]
    /// Products given the judgment of another that shows the same photo, with no call; not in `judged` (decision 2143).
    public var shared: Int = 0
    /// The models that reached their usage limit and were passed over for the next in their chain, in the order they
    /// reached it (decision 1180).
    public var limitReached: [String] = []
    /// Kinds proposed, by a model or the keyword table.
    public var proposed: Int
    /// Of `proposed`, those each fallback kind model gave after the models before it refused, by model name
    /// (decision 1120).
    public var proposedByFallback: [String: Int] = [:]
    /// Of `proposed`, those the keyword table gave after every kind model refused (decision 1121).
    public var proposedByKeywords: Int = 0
    /// Failed calls by kind.
    public var failed: [JudgeErrorKind: Int]
    /// Photos that did not download; their products were judged on their text.
    public var photosFailed: Int
    /// Furniture products still without a judgment under the current prompt.
    public var remaining: Int
    public var products: Int
    /// Failed calls by their cleaned message, those that gave one (decision 1110).
    public var failureMessages: [String: Int] = [:]
    /// Why the pass stopped when its source was removed or its terms became stricter; the status is `interrupted`
    /// (decision 1593).
    public var withdrawn: String?

    /// The messages most often given, each with its count, ties by text: at most `limit`.
    public func topFailureMessages(_ limit: Int = 5) -> [(message: String, count: Int)] {
        SuggestionPassLog.topMessages(failureMessages, limit: limit)
    }
}

/// One indexing pass over a source's latest file (the suggestions design, 5.1 to 5.4; decision 869): its records
/// normalized into `products.json`; each product the category table cannot map put to the kind proposer; each piece of
/// furniture without a judgment under the judge's prompt hash judged once, its photo downloaded first through the
/// transport, one at a time with a pause; every call a pair of lines in the pass's `calls.jsonl`. A throttle waits
/// 60 s, doubling to 960 s, and the third in a row at 960 s stops the pass; a judgment resets the wait. A run after a
/// stop skips what is judged, so a pass resumes where the last one stopped. Never a model call of its own: the judge
/// and the proposer are seams.
///
/// A product the kind proposer refuses, a refusal or a guardrail violation and nothing else, is put to each of
/// `kindFallbacks` in turn, one call each under its own model, until one answers; when the last refuses too, or there
/// is none, it is read by `SuggestionKindKeywords`, and a kind so read is recorded as the keywords' (decisions 1120 and
/// 1121). Any other failure stops the chain where it is, the product left for the next pass. A throttle backs off as
/// any other, and the retry asks the same model again, never one that refused.
///
/// The judge has a chain too, `judgeFallbacks` (decision 1180). A model that reaches its usage limit
/// (`JudgeErrorKind.isUsageLimit`) while a model after it in its chain has not is passed over for the rest of the pass,
/// in the kind chain and the judge chain alike, and the product is asked of the next one at once; the last model of a
/// chain that reaches its limit backs off as any throttle does, so a spent chain ends the pass `throttled`. A product a
/// judge refuses is asked of the next judge, that product alone, and the products after it go back to the first judge
/// not passed over. The product's photo is downloaded once and kept until the product leaves the queue, so a
/// fallback sees the photo the first judge saw.
///
/// A catalog lists each size of a rug, a bed or a print as a product of its own, all with one photo. Such a product
/// takes the judgment already made of another with that photo, and no model is asked (`SharedJudgments`, decision 2143).
public struct SuggestionIndexPass: Sendable {
    /// The first wait after a throttle, doubled up to `longestWait`.
    public static let firstWait: Duration = .seconds(60)
    public static let longestWait: Duration = .seconds(960)
    /// Throttles in a row at `longestWait` that stop the pass.
    public static let throttlesAtLongestToStop = 3
    /// The largest photo downloaded: 10 MB.
    public static let maximumPhotoBytes: Int64 = 10_000_000

    public var store: SuggestionStore
    public var source: any SuggestionSource
    public var records: [FeedRecord]
    public var problems: [String]
    /// Whether `records` are the whole of the source's catalog; only then may the pass drop products the source no
    /// longer lists (decision 911).
    public var complete: Bool
    /// What each record's source entry is stamped with: when it was fetched, when it expires and under which terms.
    public var stamp: SourceStamp?
    public var judge: any ProductJudging
    /// The judges asked once the judges before them reach their usage limit, or about a product they refused; every one
    /// judges under `judge`'s prompt hash (decision 1180).
    public var judgeFallbacks: [any ProductJudging]
    public var kindProposer: (any KindProposing)?
    /// The kind models asked in turn about a product `kindProposer` refused, each once; empty to go straight to the
    /// keyword table.
    public var kindFallbacks: [any KindProposing]
    public var transport: (any HTTPTransport)?
    /// Whether a product whose current judgment saw no photo is judged again, only once its photo has downloaded
    /// (decision 1417).
    public var retriesPhotos: Bool
    /// The most calls this pass makes.
    public var limit: Int?
    /// The pause between two photo downloads.
    public var photoPause: Duration
    public var sleep: @Sendable (Duration) async throws -> Void
    public var now: @Sendable () -> Date

    public init(
        store: SuggestionStore, source: any SuggestionSource, records: [FeedRecord], problems: [String] = [],
        complete: Bool = true, stamp: SourceStamp? = nil, judge: any ProductJudging,
        judgeFallbacks: [any ProductJudging] = [], kindProposer: (any KindProposing)?,
        kindFallbacks: [any KindProposing] = [], transport: (any HTTPTransport)?,
        retriesPhotos: Bool = false, limit: Int?,
        photoPause: Duration = .seconds(1),
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.source = source
        self.records = records
        self.problems = problems
        self.complete = complete
        self.stamp = stamp
        self.judge = judge
        self.judgeFallbacks = judgeFallbacks
        self.kindProposer = kindProposer
        self.kindFallbacks = kindProposer == nil ? [] : kindFallbacks
        self.transport = transport
        self.retriesPhotos = retriesPhotos
        self.limit = limit
        self.photoPause = photoPause
        self.sleep = sleep
        self.now = now
    }

    /// Kinds proposed between two writes of the index, so a pass that ends without warning loses at most these
    /// (decision 1587).
    static let kindsBetweenWrites = 200

    /// Runs the pass, writing `products.json` after normalizing, every `kindsBetweenWrites` kinds proposed and once more
    /// before anything is judged, however the pass ends after that (decision 1587). It stops when its source is removed
    /// or its terms allow less than they did (decision 1593).
    public func run(log: SuggestionPassLog) async throws(SuggestionStoreError) -> SuggestionPassSummary {
        var info = SuggestionPassInfo(
            source: source.id, judgeModel: judge.modelName, kindModel: kindProposer?.modelName,
            promptHash: judge.promptHash, startedAt: now())
        info.problems = problems
        info.kindFallbackModels = kindFallbacks.isEmpty ? nil : kindFallbacks.map(\.modelName)
        info.judgeFallbackModels = judgeFallbacks.isEmpty ? nil : judgeFallbacks.map(\.modelName)
        try log.write(info)
        let seenAt = now()
        var products = try store.updateProducts { existing in
            SuggestionNormalizer.normalize(
                records, source: source.id, into: existing, seenAt: seenAt, complete: complete, stamp: stamp)
        }
        let judged = try store.judgments()
        // Kinds the pass proposed and has not written yet, applied to the index as it is when they are written rather
        // than as it was when the pass began, so another writer's fresher stamps and prices stand and a product it
        // dropped stays dropped (decision 958).
        var proposedKinds: [String: (reading: SuggestionKindReading, origin: SuggestionKindOrigin)] = [:]
        var state = RunState()
        var status = SuggestionPassStatus.finished
        // The models past their usage limit, passed over for the rest of the pass in every chain (decision 1180).
        var spent: Set<String> = []
        /// The first model at or after `place` not passed over, else the chain's last, which then backs off.
        func usable(_ names: [String], from place: Int) -> Int {
            (place..<names.count).first { !spent.contains(names[$0]) } ?? names.count - 1
        }
        /// Whether a model after `place` is not passed over.
        func hasUsable(_ names: [String], after place: Int) -> Bool {
            (place + 1..<names.count).contains { !spent.contains(names[$0]) }
        }

        func writeProposedKinds() throws(SuggestionStoreError) {
            guard !proposedKinds.isEmpty else { return }
            let proposals = proposedKinds
            proposedKinds = [:]
            _ = try store.updateProducts { current in
                current.map { product in
                    guard let proposal = proposals[product.id], product.kindReading == .unmapped,
                        product.sources.contains(where: { $0.source == source.id })
                    else { return product }
                    return SuggestionNormalizer.proposing(proposal.reading, for: product, by: proposal.origin)
                }
            }
        }
        // Why the source's data may no longer be read or kept, once that is so.
        var withdrawn: String?
        /// Whether the pass may still read and keep its source's data; when it may not, the pass stops.
        func sourceStands() -> Bool {
            if withdrawn == nil, let why = withdrawal() {
                withdrawn = why
                info.problems.append(why)
                status = .interrupted
            }
            return withdrawn == nil
        }
        let recordsByID = Dictionary(records.map { ($0.itemID, $0) }, uniquingKeysWith: { first, _ in first })

        // Kinds first: a product the table cannot map is judged only once it has a kind.
        if let kindProposer {
            // Each product's place in the chain, once a model has refused it: 1 for the first fallback, and so on.
            var stage: [String: Int] = [:]
            let chain: [any KindProposing] = [kindProposer] + kindFallbacks
            let chainNames = chain.map(\.modelName)
            var index = 0
            while index < products.count, status == .finished {
                let product = products[index]
                guard product.kindReading == .unmapped, product.sources.first?.source == source.id
                else {
                    index += 1
                    continue
                }
                if proposedKinds.count >= Self.kindsBetweenWrites { try writeProposedKinds() }
                guard sourceStands() else { break }
                if let stop = state.stopBeforeCall(limit: limit) {
                    status = stop
                    break
                }
                let record = product.sources.first.flatMap { recordsByID[$0.itemID] }
                // A product a model refused earlier in this pass goes to the next model in the chain; after a throttle,
                // to the same model again, never back to one that refused it.
                let place = usable(chainNames, from: stage[product.id] ?? 0)
                let asked = chain[place]
                let callID = UUID()
                let started = now()
                try log.append(
                    SuggestionCallLine(
                        id: callID, phase: .started, productID: product.id, role: .kind, model: asked.modelName,
                        startedAt: started))
                state.calls += 1
                let outcome = await asked.propose(
                    name: product.name, category: product.category, text: record?.description ?? "")
                try log.append(
                    SuggestionCallLine(
                        id: callID, phase: .ended, productID: product.id, role: .kind, model: asked.modelName,
                        startedAt: started, endedAt: now(), latencySeconds: outcome.latencySeconds,
                        errorKind: outcome.reading == nil ? (outcome.errorKind ?? .other) : nil,
                        errorMessage: outcome.reading == nil ? outcome.errorMessage : nil))
                func propose(_ reading: SuggestionKindReading, by origin: SuggestionKindOrigin) {
                    products[index] = SuggestionNormalizer.proposing(reading, for: product, by: origin)
                    proposedKinds[product.id] = (reading, origin)
                    state.proposed += 1
                    info.failures[product.id] = nil
                    stage[product.id] = nil
                    index += 1
                }
                if let reading = outcome.reading, reading != .unmapped {
                    if place > 0 { state.proposedByFallback[asked.modelName, default: 0] += 1 }
                    propose(reading, by: .model)
                    state.resetWait()
                    continue
                }
                let kind = outcome.errorKind ?? .other
                state.failed[kind, default: 0] += 1
                state.noteMessage(outcome.errorMessage)
                info.failures[product.id] = kind
                if kind.isUsageLimit, hasUsable(chainNames, after: place) {
                    // The next model is asked at once, and this one is passed over for the rest of the pass.
                    spent.insert(asked.modelName)
                    state.limitReached.append(asked.modelName)
                    state.resetWait()
                    continue
                }
                if kind.isThrottle {
                    if let stop = await state.backOff(sleep: sleep) { status = stop }
                    continue
                }
                guard outcome.refused else {
                    stage[product.id] = nil
                    index += 1
                    continue
                }
                if place + 1 < chain.count {
                    // The next model is asked next time round the loop, after the limit and a cancel are checked.
                    stage[product.id] = place + 1
                    continue
                }
                // Every kind model refused: the keyword table, or unmapped as before.
                if let keywordKind = SuggestionKindKeywords.kind(name: product.name, category: product.category) {
                    state.proposedByKeywords += 1
                    propose(.kind(keywordKind), by: .keywords)
                } else {
                    stage[product.id] = nil
                    index += 1
                }
            }
        }

        try writeProposedKinds()

        // Then judging, this source's products alone, as for kinds: another source's photos are on hosts this pass may
        // not reach, and passes over several sources at once would each judge the same products (decision 1417).
        func isJudged(_ product: SuggestionProduct) -> Bool {
            judged[product.id]?.isCurrent(promptHash: judge.promptHash, judgedBy: judge.modelName) == true
        }
        var queue = products.indices.filter { index in
            let product = products[index]
            guard product.kind != nil, product.sources.first?.source == source.id else {
                return false
            }
            return !isJudged(product)
                || (retriesPhotos && transport != nil && product.photoURL != nil
                    && judged[product.id]?.photoSHA256 == nil)
        }
        let judges: [any ProductJudging] = [judge] + judgeFallbacks
        let judgeNames = judges.map(\.modelName)
        // Each product's place in the judge chain, once a judge has refused it.
        var judgeStage: [String: Int] = [:]
        // The product whose photo was fetched, and the photo when it downloaded: kept while the product is retried.
        var photoProduct: String?
        var heldPhoto: (file: URL, sha256: String)?
        func releasePhoto() {
            if let heldPhoto, !source.terms.mayKeepPhotos || withdrawn != nil {
                try? FileManager.default.removeItem(at: heldPhoto.file)
            }
            heldPhoto = nil
            photoProduct = nil
        }
        // One judgment serves every product waiting that shows its photo (decision 2143): those judged by an earlier
        // pass first, then each as it is made, a product whose own call failed or whose turn has not come included.
        var waiting = SharedJudgments(waiting: queue, of: products)
        func shares(of line: SuggestionJudgmentLine, for product: SuggestionProduct) -> [SuggestionJudgmentLine] {
            waiting.take(line, of: product).map { products[$0].id }.filter { $0 != product.id }
                .map { line.shared(with: $0, at: now()) }
        }
        func settle(_ lines: [SuggestionJudgmentLine]) {
            guard !lines.isEmpty else { return }
            let settled = Set(lines.map(\.productID))
            queue.removeAll { settled.contains(products[$0].id) }
            for id in settled {
                info.failures[id] = nil
                judgeStage[id] = nil
            }
            state.shared += settled.count
        }
        if sourceStands(), !Task.isCancelled {
            var lines: [SuggestionJudgmentLine] = []
            for product in products where isJudged(product) && product.sources.first?.source == source.id {
                if let line = judged[product.id] { lines += shares(of: line, for: product) }
            }
            try store.appendJudgments(lines)
            settle(lines)
        }
        var downloaded = 0
        var photoHosts = PhotoHosts()
        while let index = queue.first, status == .finished {
            guard sourceStands() else { break }
            if let stop = state.stopBeforeCall(limit: limit) {
                status = stop
                break
            }
            let product = products[index]
            if photoProduct != product.id {
                releasePhoto()
                if let transport, let address = product.photoURL, let url = URL(string: address) {
                    if photoHosts.hasRefused(url) {
                        state.photosFailed += 1
                    } else {
                        if downloaded > 0 {
                            do { try await sleep(photoPause) } catch {
                                status = .interrupted
                                break
                            }
                        }
                        downloaded += 1
                        do throws(TransportError) {
                            heldPhoto = try await download(url, for: product.id, transport: transport)
                            photoHosts.answered(url, status: nil)
                        } catch {
                            if case .status(let code) = error { photoHosts.answered(url, status: code) }
                        }
                        if heldPhoto == nil { state.photosFailed += 1 }
                    }
                }
                photoProduct = product.id
                // The pause and the download take time, in which the source may have gone.
                guard sourceStands() else { break }
            }
            // Judged already on its text, and its photo is still not to be had: a second judgment would say no more.
            if heldPhoto == nil, isJudged(product) {
                releasePhoto()
                queue.removeFirst()
                continue
            }
            let photo = heldPhoto
            let place = usable(judgeNames, from: judgeStage[product.id] ?? 0)
            let asked = judges[place]
            let record = product.sources.first.flatMap { recordsByID[$0.itemID] }
            let request = ProductJudgingRequest(
                productID: product.id, name: product.name, maker: product.maker ?? "",
                text: record?.description ?? "", photoFile: photo?.file)
            let callID = UUID()
            let started = now()
            try log.append(
                SuggestionCallLine(
                    id: callID, phase: .started, productID: product.id, role: .judge, model: asked.modelName,
                    startedAt: started))
            state.calls += 1
            let outcome = await asked.judge(request)
            try log.append(
                SuggestionCallLine(
                    id: callID, phase: .ended, productID: product.id, role: .judge, model: asked.modelName,
                    startedAt: started, endedAt: now(), latencySeconds: outcome.latencySeconds,
                    errorKind: outcome.judgment == nil ? (outcome.errorKind ?? .other) : nil,
                    errorMessage: outcome.judgment == nil ? outcome.errorMessage : nil))
            if let judgment = outcome.judgment {
                // A judgment of a product whose source went during the call is not kept.
                guard sourceStands() else { break }
                let line = SuggestionJudgmentLine(
                    productID: product.id, judgment: judgment, model: asked.modelName,
                    promptVersion: asked.promptVersion, promptHash: asked.promptHash,
                    profileVersions: asked.profileVersions, photoSHA256: photo?.sha256,
                    photoURL: photo == nil ? nil : product.photoURL, date: now())
                let others = shares(of: line, for: product)
                try store.appendJudgments([line] + others)
                state.judged += 1
                state.judgedBy[asked.modelName, default: 0] += 1
                state.resetWait()
                info.failures[product.id] = nil
                judgeStage[product.id] = nil
                releasePhoto()
                queue.removeFirst()
                settle(others)
                continue
            }
            let kind = outcome.errorKind ?? .other
            state.failed[kind, default: 0] += 1
            state.noteMessage(outcome.errorMessage)
            info.failures[product.id] = kind
            if kind.isUsageLimit, hasUsable(judgeNames, after: place) {
                // The rest of the pass goes to the next judge, this product first (decision 1180).
                spent.insert(asked.modelName)
                state.limitReached.append(asked.modelName)
                state.resetWait()
                continue
            }
            if kind.isThrottle {
                if let stop = await state.backOff(sleep: sleep) { status = stop }
                continue
            }
            if outcome.refused, hasUsable(judgeNames, after: place) {
                // The next judge is asked about this product alone, after the limit and a cancel are checked.
                judgeStage[product.id] = place + 1
                continue
            }
            judgeStage[product.id] = nil
            releasePhoto()
            queue.removeFirst()
        }
        releasePhoto()
        if status == .finished, Task.isCancelled { status = .interrupted }

        products = try store.products()
        let judgedNow = try store.judgments()
        let remaining = products.filter {
            $0.kind != nil && $0.sources.first?.source == source.id
                && judgedNow[$0.id]?.isCurrent(promptHash: judge.promptHash, judgedBy: judge.modelName) != true
        }.count
        info.endedAt = now()
        info.status = status
        info.products = products.count
        info.judged = state.judged
        info.judgedBy = state.judgedBy.isEmpty ? nil : state.judgedBy
        info.shared = state.shared > 0 ? state.shared : nil
        info.limitReached = state.limitReached.isEmpty ? nil : state.limitReached
        info.proposed = state.proposed
        info.proposedByFallback = state.proposedByFallback.isEmpty ? nil : state.proposedByFallback
        info.proposedByKeywords = state.proposedByKeywords
        info.photosFailed = state.photosFailed
        try log.write(info)
        return SuggestionPassSummary(
            status: status, calls: state.calls, judged: state.judged, judgedBy: state.judgedBy,
            shared: state.shared, limitReached: state.limitReached, proposed: state.proposed,
            proposedByFallback: state.proposedByFallback, proposedByKeywords: state.proposedByKeywords,
            failed: state.failed, photosFailed: state.photosFailed, remaining: remaining, products: products.count,
            failureMessages: state.messages, withdrawn: withdrawn)
    }

    /// Why the pass may no longer read or keep its source's data, or `nil` while it may (decision 1593): the source is
    /// gone from the store, or its effective terms, the owner's tightenings included, allow less than when the pass
    /// began. Only a catalog's source is asked; the made-up feed is built in and its terms never change.
    private func withdrawal() -> String? {
        guard source is PluginSource else { return nil }
        guard let now = SourceRegistry.loadInstalled(store: store).source(id: source.id)?.terms else {
            return "The source \(source.id) was removed during the pass, so the pass stopped."
        }
        let before = source.terms
        let lost =
            (before.mayStoreProducts && !now.mayStoreProducts) || (before.mayKeepPhotos && !now.mayKeepPhotos)
            || (before.automatedAccess != .none && now.automatedAccess == .none)
        return lost ? "The terms of \(source.id) became stricter during the pass, so the pass stopped." : nil
    }

    /// Downloads a product's photo into `photos/<id>.<ext>` and hashes it; nil when what came is no photo or cannot be
    /// kept.
    private func download(
        _ url: URL, for productID: String, transport: any HTTPTransport
    ) async throws(TransportError) -> (file: URL, sha256: String)? {
        let known = ["jpg", "jpeg", "png", "webp", "heic"]
        let ext = known.contains(url.pathExtension.lowercased()) ? url.pathExtension.lowercased() : "jpg"
        let file = store.photos.appending(path: "\(productID).\(ext)")
        do {
            try FileManager.default.createDirectory(at: store.photos, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        do throws(TransportError) {
            try await transport.download(url, to: file, maximumBytes: Self.maximumPhotoBytes, progress: { _ in })
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
        do {
            let data = try Data(contentsOf: file)
            // A store may answer a photo it no longer has with its home page (decision 2147).
            guard !Self.isWebPage(data) else {
                try? FileManager.default.removeItem(at: file)
                return nil
            }
            return (file, SHA256Digest.hex(of: data))
        } catch {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
    }

    /// Whether `data` is a page of text rather than an image: its first character, a byte order mark and white space
    /// aside, opens a tag. No format a photo is kept in starts so.
    static func isWebPage(_ data: Data) -> Bool {
        let start = data.prefix(512).drop { [0xEF, 0xBB, 0xBF, 0x09, 0x0A, 0x0D, 0x20].contains($0) }
        return start.first == UInt8(ascii: "<")
    }

    /// The pass's counters and its backoff.
    private struct RunState {
        var calls = 0
        var judged = 0
        var judgedBy: [String: Int] = [:]
        var shared = 0
        var limitReached: [String] = []
        var proposed = 0
        var proposedByFallback: [String: Int] = [:]
        var proposedByKeywords = 0
        var photosFailed = 0
        var failed: [JudgeErrorKind: Int] = [:]
        var messages: [String: Int] = [:]
        var wait = SuggestionIndexPass.firstWait
        var throttlesAtLongest = 0

        mutating func noteMessage(_ message: String?) {
            if let text = message.flatMap(SuggestionCallLine.cleaned) { messages[text, default: 0] += 1 }
        }

        func stopBeforeCall(limit: Int?) -> SuggestionPassStatus? {
            if Task.isCancelled { return .interrupted }
            if let limit, calls >= limit { return .stoppedAtLimit }
            return nil
        }

        mutating func resetWait() {
            wait = SuggestionIndexPass.firstWait
            throttlesAtLongest = 0
        }

        /// Waits after a throttle; returns the status that stops the pass, if any.
        mutating func backOff(sleep: @Sendable (Duration) async throws -> Void) async -> SuggestionPassStatus? {
            if wait >= SuggestionIndexPass.longestWait {
                throttlesAtLongest += 1
                if throttlesAtLongest >= SuggestionIndexPass.throttlesAtLongestToStop { return .throttled }
            }
            do {
                try await sleep(wait)
            } catch {
                return .interrupted
            }
            wait = min(wait * 2, SuggestionIndexPass.longestWait)
            return nil
        }
    }
}
