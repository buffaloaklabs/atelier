import AtelierCore
import Foundation
import Synchronization

/// What the style judge is shown of one of the owner's pieces (decision 1062): its name, maker, kind, the page's
/// selection and the finishes in words, and one image, its main photo or a picture of its model. Never the owner's
/// notes.
public struct PieceStyleRequest: Sendable, Equatable {
    public var pieceID: String
    public var name: String
    public var maker: String
    public var text: String
    /// The image file: the catalog entry's main photo, or a PNG drawn of the model.
    public var imageFile: URL
    /// `photo` or `modelRender`.
    public var origin: PieceStyle.Origin
    /// The digest the reading records: the photo's, or the model file's for a render.
    public var sourceSHA256: String

    public init(
        pieceID: String, name: String, maker: String, text: String, imageFile: URL, origin: PieceStyle.Origin,
        sourceSHA256: String
    ) {
        self.pieceID = pieceID
        self.name = name
        self.maker = maker
        self.text = text
        self.imageFile = imageFile
        self.origin = origin
        self.sourceSHA256 = sourceSHA256
    }

    /// The request for `piece` over `imageFile`: its kind, the page's selection and its finishes as the text.
    public static func make(
        for piece: Piece, imageFile: URL, origin: PieceStyle.Origin, sourceSHA256: String
    ) -> PieceStyleRequest {
        var lines = ["Kind: \(piece.kind.rawValue)."]
        lines += SelectionText.lines(piece.selection, kind: nil)
        let finishes = (piece.finishes ?? []).map { finish in
            finish.part == .legs ? "\(finish.optionValue) legs" : finish.optionValue
        }
        if !finishes.isEmpty { lines.append("Finished in: \(finishes.joined(separator: ", ")).") }
        // A product page's name and maker are cleaned as data before they reach a prompt (decision 1071).
        return PieceStyleRequest(
            pieceID: piece.id, name: QuotedName.clean(piece.name), maker: QuotedName.clean(piece.maker ?? ""),
            text: lines.joined(separator: "\n"),
            imageFile: imageFile, origin: origin, sourceSHA256: sourceSHA256)
    }
}

/// One judgment's result: the reading, or why there is none.
public struct PieceStyleOutcome: Sendable, Equatable {
    public var judged: PieceStyle.Judged?
    public var errorKind: JudgeErrorKind?
    /// Why the accounting refused the call, so none was made: the launch's cap, or the ledger.
    public var refusal: String?
    /// The image did not decode, so no call was made (decision 1072): never judged from the text alone.
    public var imageUnreadable: Bool

    public init(
        judged: PieceStyle.Judged?, errorKind: JudgeErrorKind? = nil, refusal: String? = nil,
        imageUnreadable: Bool = false
    ) {
        self.judged = judged
        self.errorKind = errorKind
        self.refusal = refusal
        self.imageUnreadable = imageUnreadable
    }

    /// The outcome for an image that does not decode: no call.
    public static let unreadableImage = PieceStyleOutcome(judged: nil, errorKind: .setup, imageUnreadable: true)
}

/// The style judge behind a seam for the owner's pieces (decision 1063): the app's `StudioPieceStyleJudge` over the
/// launch's budget, the CLI's adapter over the ledger, `StandInPieceStyleJudge` in tests and screenshots. Every real
/// call is counted by the implementation.
public protocol PieceStyleJudging: Sendable {
    /// The models the owner may pick, by registry name.
    var modelNames: [String] { get }
    var promptVersion: Int { get }
    func judge(_ request: PieceStyleRequest, profiles: [DesignProfile], modelName: String) async -> PieceStyleOutcome
}

/// A made-up judge for tests and screenshots: `answer` gives each request's judgment, or `nil` for an answer failure,
/// and every request is kept.
public final class StandInPieceStyleJudge: PieceStyleJudging, Sendable {
    public let modelNames: [String]
    public let promptVersion: Int
    private let answer: @Sendable (PieceStyleRequest, [DesignProfile]) async -> StyleJudgment?
    private let refusal: String?
    private let date: Date
    private let unreadable: @Sendable (Data) -> Bool
    private let state = Mutex<[PieceStyleRequest]>([])

    public init(
        modelNames: [String] = ["stand-in"], promptVersion: Int = 2, refusal: String? = nil,
        date: Date = Date(timeIntervalSince1970: 1_800_000_000),
        unreadable: @escaping @Sendable (Data) -> Bool = { _ in false },
        answer: @escaping @Sendable (PieceStyleRequest, [DesignProfile]) async -> StyleJudgment?
    ) {
        self.unreadable = unreadable
        self.modelNames = modelNames
        self.promptVersion = promptVersion
        self.refusal = refusal
        self.date = date
        self.answer = answer
    }

    /// The requests judged, in order.
    public var requests: [PieceStyleRequest] { state.withLock { $0 } }

    public func judge(
        _ request: PieceStyleRequest, profiles: [DesignProfile], modelName: String
    ) async -> PieceStyleOutcome {
        if let refusal { return PieceStyleOutcome(judged: nil, errorKind: .setup, refusal: refusal) }
        // As the live judges do with an image that does not decode, a missing or empty file makes no call.
        guard let data = try? Data(contentsOf: request.imageFile), !data.isEmpty, !unreadable(data) else {
            return .unreadableImage
        }
        state.withLock { $0.append(request) }
        guard let judgment = await answer(request, profiles) else {
            return PieceStyleOutcome(judged: nil, errorKind: .answer)
        }
        return PieceStyleOutcome(
            judged: PieceStyle.Judged(
                origin: request.origin, judgment: judgment, model: modelName, promptVersion: promptVersion,
                profileVersions: Dictionary(profiles.map { ($0.id, $0.version) }, uniquingKeysWith: { a, _ in a }),
                sourceSHA256: request.sourceSHA256, date: date))
    }

    /// A made-up judgment: `typical` and `compatible` as given, every other profile of `profiles` off.
    public static func judgment(
        typical: [String], compatible: [String] = [], profiles: [DesignProfile], kind: FurnitureKind? = nil
    ) -> StyleJudgment {
        var verdicts: [String: StyleVerdict] = [:]
        for profile in profiles {
            verdicts[profile.id] =
                typical.contains(profile.id) ? .typical : compatible.contains(profile.id) ? .compatible : .off
        }
        return StyleJudgment(
            verdicts: verdicts, kind: kind, notFurniture: false, materials: [], visualWeight: .medium,
            legs: .exposed, ornament: .none, droppedMaterials: 0)
    }
}
