#if os(macOS)
    import AtelierStudio
    import Foundation
    import RealityKit

    /// The live `CaptureProcessing` (decision 424): one `PhotogrammetrySession` over a folder of photos with object
    /// masking on, asked for every level of detail in one `process(requests:)` call, so the photos are aligned and the
    /// point cloud built once (decision 425). Cancelling the task cancels the session. No test makes one
    /// (`noTestRunsPhotogrammetry`).
    public struct PhotogrammetryCaptureProcessor: CaptureProcessing {
        public init() {}

        public var isSupported: Bool { PhotogrammetrySession.isSupported }

        public func process(
            images: URL, outputs: [CaptureDetail: URL], progress: @escaping @Sendable (CaptureProgress) -> Void
        ) async throws(CaptureProcessingError) -> CaptureOutputs {
            guard PhotogrammetrySession.isSupported else { throw .unsupported }
            guard outputs[.medium] != nil else { throw .failed("No medium model was asked for.") }
            var configuration = PhotogrammetrySession.Configuration()
            configuration.isObjectMaskingEnabled = true
            let session: PhotogrammetrySession
            do {
                session = try PhotogrammetrySession(input: images, configuration: configuration)
            } catch {
                throw .failed(error.localizedDescription)
            }
            let requests = outputs.sorted { $0.key < $1.key }.map { detail, url in
                PhotogrammetrySession.Request.modelFile(url: url, detail: detail.sessionDetail)
            }
            let run = Run(requestCount: requests.count)
            do {
                try session.process(requests: requests)
            } catch {
                throw .failed(error.localizedDescription)
            }
            let box = SessionBox(session: session, run: run)
            let result = await withTaskCancellationHandler {
                await box.outcome(progress: progress)
            } onCancel: {
                box.cancel()
            }
            return try result.get()
        }
    }

    /// The session and its run, handed between the outputs' loop and the cancellation handler. `cancel()` may be
    /// called from any thread; the loop alone reads the run.
    private final class SessionBox: @unchecked Sendable {
        let session: PhotogrammetrySession
        let run: Run

        init(session: PhotogrammetrySession, run: Run) {
            self.session = session
            self.run = run
        }

        func outcome(
            progress: @escaping @Sendable (CaptureProgress) -> Void
        ) async -> Result<CaptureOutputs, CaptureProcessingError> {
            do {
                for try await output in session.outputs {
                    if let outcome = run.take(output, progress: progress) { return outcome }
                }
                return Task.isCancelled ? .failure(.canceled) : run.finish()
            } catch {
                return .failure(Task.isCancelled ? .canceled : .failed(error.localizedDescription))
            }
        }

        func cancel() {
            session.cancel()
        }
    }

    extension CaptureDetail {
        var sessionDetail: PhotogrammetrySession.Request.Detail {
            switch self {
            case .medium: .medium
            case .full: .full
            }
        }

        init?(_ detail: PhotogrammetrySession.Request.Detail) {
            switch detail {
            case .medium: self = .medium
            case .full: self = .full
            default: return nil
            }
        }
    }

    /// One session's outputs gathered: the progress of each request, the files finished, the photos skipped.
    private final class Run: @unchecked Sendable {
        let requestCount: Int
        var fractions: [CaptureDetail: Double] = [:]
        var stage: String?
        var remaining: Double?
        var skipped = 0
        var models: [CaptureDetail: URL] = [:]
        var errors: [String] = []

        init(requestCount: Int) {
            self.requestCount = requestCount
        }

        /// Applies one output; returns the outcome once the session has ended.
        func take(
            _ output: PhotogrammetrySession.Output, progress: (CaptureProgress) -> Void
        ) -> Result<CaptureOutputs, CaptureProcessingError>? {
            switch output {
            case .requestProgress(let request, let fraction):
                if let detail = detail(of: request) { fractions[detail] = fraction }
            case .requestProgressInfo(_, let info):
                remaining = info.estimatedRemainingTime
                if let processingStage = info.processingStage { stage = Run.words(processingStage) }
            case .requestComplete(let request, let result):
                if case .modelFile(let url) = result, let detail = detail(of: request) {
                    models[detail] = url
                    fractions[detail] = 1
                }
            case .requestError(_, let error):
                errors.append(error.localizedDescription)
            case .skippedSample, .invalidSample:
                skipped += 1
            case .processingComplete:
                return finish()
            case .processingCancelled:
                return .failure(.canceled)
            default:
                break
            }
            let fraction = fractions.values.reduce(0, +) / Double(max(requestCount, 1))
            progress(
                CaptureProgress(
                    fraction: min(1, fraction), stage: stage, skippedPhotos: skipped, secondsRemaining: remaining))
            return nil
        }

        func finish() -> Result<CaptureOutputs, CaptureProcessingError> {
            guard models[.medium] != nil else {
                return .failure(.failed(errors.first ?? "Object Capture made no model."))
            }
            return .success(CaptureOutputs(models: models, skippedPhotos: skipped))
        }

        private func detail(of request: PhotogrammetrySession.Request) -> CaptureDetail? {
            if case .modelFile(_, let detail, _) = request { return CaptureDetail(detail) }
            return nil
        }

        static func words(_ stage: PhotogrammetrySession.Output.ProcessingStage) -> String {
            switch stage {
            case .preProcessing: "Preparing the photos"
            case .imageAlignment: "Aligning the photos"
            case .pointCloudGeneration: "Building the point cloud"
            case .meshGeneration: "Building the mesh"
            case .textureMapping: "Mapping the textures"
            case .optimization: "Optimizing the model"
            @unknown default: "Processing"
            }
        }
    }
#endif
