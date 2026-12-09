import Foundation
import Synchronization

/// A level of detail a capture is processed at (decision 425): `medium`, the working model the export and the send
/// read, and `full`, kept beside it for Quick Look and AirDrop.
public enum CaptureDetail: String, Sendable, CaseIterable, Comparable {
    case medium
    case full

    public static func < (lhs: CaptureDetail, rhs: CaptureDetail) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

/// How far processing has come: a fraction in [0, 1], the stage in words when the processor says, the photos it has
/// skipped, and the time it expects to take still.
public struct CaptureProgress: Sendable, Equatable {
    public var fraction: Double
    public var stage: String?
    public var skippedPhotos: Int
    public var secondsRemaining: Double?

    public init(fraction: Double = 0, stage: String? = nil, skippedPhotos: Int = 0, secondsRemaining: Double? = nil) {
        self.fraction = fraction
        self.stage = stage
        self.skippedPhotos = skippedPhotos
        self.secondsRemaining = secondsRemaining
    }
}

/// What processing made: a file for each level of detail that finished, and the photos it skipped.
public struct CaptureOutputs: Sendable, Equatable {
    public var models: [CaptureDetail: URL]
    public var skippedPhotos: Int

    public init(models: [CaptureDetail: URL], skippedPhotos: Int) {
        self.models = models
        self.skippedPhotos = skippedPhotos
    }
}

/// Builds models from a folder of photos (decision 424). The app passes the live one, over `PhotogrammetrySession`
/// (`AtelierObjectCapture`); tests and screenshots pass `StandInCaptureProcessor`. A cancelled task stops the work and
/// throws `canceled`.
public protocol CaptureProcessing: Sendable {
    /// Whether this Mac can process captures at all.
    var isSupported: Bool { get }

    /// Processes the photos in `images` into one file per level of detail in `outputs`, in one pass, calling
    /// `progress` as it goes, from any thread. Succeeds when the medium model was made; a full one that failed is left
    /// out of the result.
    func process(
        images: URL, outputs: [CaptureDetail: URL], progress: @escaping @Sendable (CaptureProgress) -> Void
    ) async throws(CaptureProcessingError) -> CaptureOutputs
}

public enum CaptureProcessingError: Error, Sendable, Equatable, CustomStringConvertible {
    /// This Mac cannot run Object Capture.
    case unsupported
    case canceled
    case failed(String)

    public var description: String {
        switch self {
        case .unsupported: "This Mac cannot build models from photos."
        case .canceled: "Processing was canceled."
        case .failed(let reason): "The model could not be built: \(reason)"
        }
    }
}

/// A made-up processor for tests and screenshots: it runs no photogrammetry and reads no photo.
public final class StandInCaptureProcessor: CaptureProcessing {
    public enum Mode: String, Sendable, CaseIterable {
        /// Reports progress, then copies the model it was given (else the capture's own `models/*.usdz`) to each output.
        case done
        /// Reports `fraction` 0.42 with three photos skipped, then waits until cancelled.
        case processing
        /// Reports some progress, then fails.
        case failing
        /// Says this Mac cannot process captures.
        case unsupported
    }

    public let mode: Mode
    /// The model `done` copies; `nil` takes the first `.usdz` in the `models/` folder beside the images.
    public let model: URL?
    private let calls = Mutex(0)

    public init(_ mode: Mode, model: URL? = nil) {
        self.mode = mode
        self.model = model
    }

    /// How many times `process` was called.
    public var callCount: Int { calls.withLock { $0 } }

    public var isSupported: Bool { mode != .unsupported }

    public func process(
        images: URL, outputs: [CaptureDetail: URL], progress: @escaping @Sendable (CaptureProgress) -> Void
    ) async throws(CaptureProcessingError) -> CaptureOutputs {
        calls.withLock { $0 += 1 }
        switch mode {
        case .unsupported:
            throw .unsupported
        case .failing:
            progress(CaptureProgress(fraction: 0.2, stage: "Aligning photos", skippedPhotos: 1))
            throw .failed("Too few of the photos could be aligned.")
        case .processing:
            progress(
                CaptureProgress(fraction: 0.42, stage: "Building the mesh", skippedPhotos: 3, secondsRemaining: 95))
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
            throw .canceled
        case .done:
            for step in 1...4 {
                if Task.isCancelled { throw .canceled }
                progress(CaptureProgress(fraction: Double(step) / 4, stage: "Building the mesh", skippedPhotos: 2))
                await Task.yield()
            }
            let source =
                model
                ?? PieceCapture.phoneModel(in: images.deletingLastPathComponent())
            guard let source else { throw .failed("The stand-in has no model to give.") }
            for (_, url) in outputs {
                do {
                    try? FileManager.default.removeItem(at: url)
                    try FileManager.default.copyItem(at: source, to: url)
                } catch {
                    throw .failed(error.localizedDescription)
                }
            }
            return CaptureOutputs(models: outputs, skippedPhotos: 2)
        }
    }
}
