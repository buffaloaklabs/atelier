#if os(macOS)
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// The live finisher (decision 545): `PieceFinisher` over the working model and the full one, into
    /// `<workFolder>/finished-<id>/`, off the main actor. The catalog's models are never changed.
    public struct ListingModelFinisher: ModelFinishing {
        public init() {}

        public func finish(working: URL, full: URL?, request: FinishRequest, workFolder: URL)
            async throws(ModelFinishError) -> FinishedModel
        {
            let outcome = await Task.detached(priority: .userInitiated) {
                () -> Result<FinishedModel, ModelFinishError> in
                let folder = workFolder.appending(path: "finished-\(UUID().uuidString)", directoryHint: .isDirectory)
                let finishing = PieceFinishRequest(mirror: request.mirror, frontTurnDegrees: request.frontTurnDegrees)
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                } catch {
                    return .failure(.failed("Its folder could not be made: \(error.localizedDescription)"))
                }
                do throws(PieceFinishError) {
                    let workingResult = try PieceFinisher.finish(
                        modelAt: working, request: finishing, to: folder.appending(path: "working.usdz"))
                    if Task.isCancelled { return .failure(.canceled) }
                    var notes = workingResult.notes
                    var fullURL: URL?
                    if let full {
                        // A full model that cannot be finished is left out rather than shown unlike the working one.
                        do throws(PieceFinishError) {
                            fullURL =
                                try PieceFinisher.finish(
                                    modelAt: full, request: finishing, to: folder.appending(path: "full.usdz")
                                ).url
                        } catch {
                            notes.append("The full-detail model was left out: \(error.description)")
                        }
                    }
                    return .success(
                        FinishedModel(
                            working: workingResult.url, full: fullURL, mirrored: workingResult.mirrored, notes: notes))
                } catch {
                    return .failure(.failed(error.description))
                }
            }.value
            return try outcome.get()
        }
    }
#endif
