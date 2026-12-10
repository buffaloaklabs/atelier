import AtelierCore
import Foundation
import Synchronization

/// What to do to a piece's model found or generated from a page: mirror it to the hand chosen (decision 545).
public struct FinishRequest: Sendable, Equatable {
    public var mirror: Bool
    /// The turn about +y that brings the model's front to +z, as its catalog entry records it.
    public var frontTurnDegrees: Double

    public init(mirror: Bool, frontTurnDegrees: Double) {
        self.mirror = mirror
        self.frontTurnDegrees = frontTurnDegrees
    }
}

/// A finished copy of a model's working file and its full one, and what was done.
public struct FinishedModel: Sendable, Equatable {
    public var working: URL
    public var full: URL?
    public var mirrored: Bool
    public var notes: [String]

    public init(working: URL, full: URL?, mirrored: Bool, notes: [String] = []) {
        self.working = working
        self.full = full
        self.mirrored = mirrored
        self.notes = notes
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
/// a model mirrored when asked, though its copies are not.
public final class StandInFinisher: ModelFinishing {
    private let received = Mutex<[FinishRequest]>([])

    public init() {}

    /// The requests made so far, in order.
    public var requests: [FinishRequest] { received.withLock { $0 } }

    public func finish(working: URL, full: URL?, request: FinishRequest, workFolder: URL) async throws(ModelFinishError)
        -> FinishedModel
    {
        received.withLock { $0.append(request) }
        let folder = workFolder.appending(path: "finished-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let workingCopy = folder.appending(path: "working.usdz")
            try FileManager.default.copyItem(at: working, to: workingCopy)
            var fullCopy: URL?
            if let full {
                let target = folder.appending(path: "full.usdz")
                try FileManager.default.copyItem(at: full, to: target)
                fullCopy = target
            }
            return FinishedModel(working: workingCopy, full: fullCopy, mirrored: request.mirror)
        } catch {
            throw .failed("The stand-in could not copy the model: \(error.localizedDescription)")
        }
    }
}
