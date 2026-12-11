import AtelierCore
import Foundation
import Synchronization

/// The fabric a model's upholstery is baked in (decision 547): the page's swatch, or a photo of the product in the
/// fabric, whose color a made-up weave takes.
public enum UpholsteryFinish: Sendable, Equatable {
    /// The page's swatch image, downloaded to `file`, spanning `meters` across when the page says.
    case swatch(file: URL, meters: Double?)
    /// A photo of the product in the fabric, downloaded to `file`.
    case photo(file: URL)
}

/// What to do to a piece's model found or generated from a page: mirror it to the hand chosen (decision 545), and bake
/// the page's fabric and leg finish onto it (decisions 546 and 547).
public struct FinishRequest: Sendable, Equatable {
    public var mirror: Bool
    /// The turn about +y that brings the model's front to +z, as its catalog entry records it.
    public var frontTurnDegrees: Double
    public var upholstery: UpholsteryFinish?
    /// The legs' color, a built-in finish's.
    public var legs: LabColor?
    /// The piece's turn and size, so the fabric is baked at the piece's real size (decision 552); `nil` in the placing
    /// step, before the size is known.
    public var placement: Placement?

    /// The turn and size the house's copy of the model will have.
    public struct Placement: Sendable, Equatable {
        public var yawDegrees: Double
        public var size: ItemSize

        public init(yawDegrees: Double, size: ItemSize) {
            self.yawDegrees = yawDegrees
            self.size = size
        }
    }

    public init(mirror: Bool, frontTurnDegrees: Double, upholstery: UpholsteryFinish? = nil, legs: LabColor? = nil) {
        self.mirror = mirror
        self.frontTurnDegrees = frontTurnDegrees
        self.upholstery = upholstery
        self.legs = legs
    }

    /// The parts the request finishes.
    public var parts: Set<AppliedFinish.Part> {
        var parts: Set<AppliedFinish.Part> = []
        if upholstery != nil { parts.insert(.upholstery) }
        if legs != nil { parts.insert(.legs) }
        return parts
    }
}

/// A finished copy of a model's working file and its full one, and what was done.
public struct FinishedModel: Sendable, Equatable {
    public var working: URL
    public var full: URL?
    public var mirrored: Bool
    public var notes: [String]
    /// The parts whose finish was baked.
    public var recolored: Set<AppliedFinish.Part>
    /// The fabric's color, read from the swatch or the photo, when the upholstery was baked.
    public var fabricColor: LabColor?

    public init(
        working: URL, full: URL?, mirrored: Bool, notes: [String] = [], recolored: Set<AppliedFinish.Part> = [],
        fabricColor: LabColor? = nil
    ) {
        self.working = working
        self.full = full
        self.mirrored = mirrored
        self.notes = notes
        self.recolored = recolored
        self.fabricColor = fabricColor
    }
}

/// Why a model could not be finished.
public enum ModelFinishError: Error, Sendable, Equatable, CustomStringConvertible {
    case failed(String)
    case canceled

    public var description: String {
        switch self {
        case .failed(let reason): reason
        case .canceled: "Canceled."
        }
    }
}

/// Writes finished copies of a model into a work folder, never changing the catalog's (decision 545); the live one
/// is `AtelierListing`'s `ListingModelFinisher`.
public protocol ModelFinishing: Sendable {
    func finish(working: URL, full: URL?, request: FinishRequest, workFolder: URL) async throws(ModelFinishError)
        -> FinishedModel
}

/// A finisher for tests and screenshots: copies the files as they are, and records each request it got; it reports
/// a model mirrored and its parts recolored when asked, though its copies are not, and with `legsFound` false says no
/// legs were found, as the live finisher does.
public final class StandInFinisher: ModelFinishing {
    private let received = Mutex<[FinishRequest]>([])
    private let legsFound: Bool
    private let paint: Paint?

    /// Writes a copy of the model at the first URL to the second with the parts named painted a made-up flat tint,
    /// so a screenshot's before and after differ (decision 547); `ListingScriptAssets` gives one.
    public typealias Paint = @Sendable (URL, Set<AppliedFinish.Part>, URL) throws -> Void

    /// The fabric's color it reports: a made-up oatmeal.
    public static let fabricColor = LabColor(l: 78, a: 2, b: 11)

    public init(legsFound: Bool = true, paint: Paint? = nil) {
        self.legsFound = legsFound
        self.paint = paint
    }

    /// The requests made so far, in order.
    public var requests: [FinishRequest] { received.withLock { $0 } }

    public func finish(working: URL, full: URL?, request: FinishRequest, workFolder: URL) async throws(ModelFinishError)
        -> FinishedModel
    {
        received.withLock { $0.append(request) }
        let folder = workFolder.appending(path: "finished-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var recolored = request.parts
            var notes: [String] = []
            if !legsFound, request.legs != nil {
                recolored.remove(.legs)
                notes.append(FinishPlan.noLegsSentence)
            }
            func write(_ source: URL, to target: URL) throws {
                if let paint, !recolored.isEmpty {
                    try paint(source, recolored, target)
                } else {
                    try FileManager.default.copyItem(at: source, to: target)
                }
            }
            let workingCopy = folder.appending(path: "working.usdz")
            try write(working, to: workingCopy)
            var fullCopy: URL?
            if let full {
                let target = folder.appending(path: "full.usdz")
                try write(full, to: target)
                fullCopy = target
            }
            return FinishedModel(
                working: workingCopy, full: fullCopy, mirrored: request.mirror, notes: notes, recolored: recolored,
                fabricColor: request.upholstery == nil ? nil : Self.fabricColor)
        } catch {
            throw .failed("The stand-in could not copy the model: \(error)")
        }
    }
}
