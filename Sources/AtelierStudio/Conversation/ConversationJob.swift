import AtelierCore
import Foundation

/// One request from the owner's words to a turn (decision 1212): refused before any call when it is empty or too long,
/// read by the parser's chain, and resolved into proposals by `EditResolver`. It applies nothing.
public enum ConversationJob {
    /// `request.words` is replaced by `words`, whitespace folded.
    ///
    /// `seed` gives the seed of a search for another arrangement. The scope is known only once the request is read, so
    /// the job asks for it then, once, for the search the resolver runs; the window answers with
    /// `Conversation.seed(for:)`. Without it, `context.alternativeSeed` is used.
    ///
    /// Canceling the task ends a model call in flight and the search; `shouldStop` is read before the call, after it and
    /// during the search. Either way the turn is `.failed(ConversationText.canceled)`, whatever was read by then.
    public static func run(
        words: String, parser: any EditParsing, chosen: String?, request: EditParseRequest,
        context: EditResolverContext, seed: (@Sendable (AlternativeScope) async -> UInt64)? = nil,
        shouldStop: @Sendable () -> Bool
    ) async -> ConversationTurn {
        await turn(
            words: words, parser: parser, chosen: chosen, request: request, context: context, seed: seed,
            shouldStop: shouldStop, resolve: { await EditResolver.resolve($0, in: $1, shouldStop: $2) })
    }

    /// What resolves the edits read: `EditResolver.resolve`, or a test's stand-in.
    typealias Resolve =
        @Sendable (_ edits: [RequestedEdit], _ context: EditResolverContext, _ shouldStop: @Sendable () -> Bool) async
        -> EditResolution

    /// `run` over `resolve`.
    static func turn(
        words: String, parser: any EditParsing, chosen: String?, request: EditParseRequest,
        context: EditResolverContext, seed: (@Sendable (AlternativeScope) async -> UInt64)?,
        shouldStop: @Sendable () -> Bool, resolve: @escaping Resolve
    ) async -> ConversationTurn {
        let words = Conversation.folded(words)
        func turn(
            _ answer: ConversationTurn.Answer, by modelName: String? = nil, offersModelChoice: Bool = false
        ) -> ConversationTurn {
            ConversationTurn(
                words: words, answer: answer, modelName: modelName, offersModelChoice: offersModelChoice)
        }
        if let refusal = Conversation.refusalBeforeCall(words) { return turn(.refusal(refusal)) }
        guard !parser.chain(chosen: chosen).isEmpty else {
            return turn(.failed(ConversationText.chooseAModel), offersModelChoice: true)
        }
        if shouldStop() || Task.isCancelled { return turn(.failed(ConversationText.canceled)) }

        var request = request
        request.words = words
        let result = await parser.parse(request, chosen: chosen)
        if shouldStop() || Task.isCancelled { return turn(.failed(ConversationText.canceled)) }

        switch result.parsed {
        case nil:
            return turn(
                .failed(result.failure ?? ConversationText.notRead), offersModelChoice: result.offersModelChoice)
        case .question(let question):
            return turn(
                .question(question), by: result.modelName, offersModelChoice: result.offersModelChoice)
        case .edits(let edits, let dropped):
            // The resolver runs only the first search (decision 1206).
            let search = edits.first {
                $0.isResolvedBySearch && EditResolver.cabinetry(changedBy: $0, in: context).isEmpty
            }
            var context = context
            if let seed, let scope = search.flatMap(scope(of:)) { context.alternativeSeed = await seed(scope) }
            let resolution = await resolve(edits, context, { shouldStop() || Task.isCancelled })
            if shouldStop() || Task.isCancelled { return turn(.failed(ConversationText.canceled)) }
            return turn(
                answer(resolution, search: search, notes: dropped.map(ConversationText.leftOut)), by: result.modelName)
        }
    }

    /// The scope a search rearranges, whose seed it takes; a zone given a new purpose is rearranged as the zone is.
    private static func scope(of search: RequestedEdit) -> AlternativeScope? {
        switch search {
        case .tryAlternative(let scope): scope
        case .changeZoneIntent(let zoneID, _): .zone(id: zoneID)
        default: nil
        }
    }

    /// The resolution as an answer, `notes` for what the parse dropped added to each proposal or after a refusal. A
    /// search that found nothing is a refusal, so a turn's proposals are never empty.
    private static func answer(
        _ resolution: EditResolution, search: RequestedEdit?, notes: [String]
    ) -> ConversationTurn.Answer {
        switch resolution {
        case .question(let question):
            return .question(question)
        case .refusal(let refusal):
            return .refusal(([refusal] + notes).joined(separator: " "))
        case .proposals(let proposals) where proposals.isEmpty:
            let nothing = search.map(ConversationText.foundNothing) ?? ConversationText.notRead
            return .refusal(([nothing] + notes).joined(separator: " "))
        case .proposals(var proposals):
            for index in proposals.indices { proposals[index].notes += notes }
            return .proposals(proposals)
        }
    }
}
