#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// The live finisher (decisions 545 to 547): `PieceFinisher` over the working model and the full one, into
    /// `<workFolder>/finished-<id>/`, off the main actor. A swatch is read and made to tile at its stated width; a
    /// photo of the fabric gives its color to a made-up weave. The catalog's models are never changed.
    public struct ListingModelFinisher: ModelFinishing {
        public init() {}

        public func finish(working: URL, full: URL?, request: FinishRequest, workFolder: URL)
            async throws(ModelFinishError) -> FinishedModel
        {
            // A detached task does not inherit cancellation, so the caller's reaches the bake through a flag
            // (decision 551).
            let cancellation = FinishCancellation()
            let outcome = await withTaskCancellationHandler {
                await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) {
                    Self.finish(
                        working: working, full: full, request: request, workFolder: workFolder,
                        cancellation: cancellation)
                }.value
            } onCancel: {
                cancellation.cancel()
            }
            return try outcome.get()
        }

        static func finish(
            working: URL, full: URL?, request: FinishRequest, workFolder: URL, cancellation: FinishCancellation
        ) -> Result<FinishedModel, ModelFinishError> {
            if cancellation.isCanceled { return .failure(.canceled) }
            let folder = workFolder.appending(path: "finished-\(UUID().uuidString)", directoryHint: .isDirectory)
            var finishing = PieceFinishRequest(
                mirror: request.mirror, frontTurnDegrees: request.frontTurnDegrees, legs: request.legs)
            finishing.cancellation = cancellation
            finishing.placement = request.placement.map { ($0.yawDegrees, $0.size) }
            var fabricColor: LabColor?
            var sourceNotes: [String] = []
            switch request.upholstery {
            case .swatch(let file, let meters):
                if let image = FinishImage.read(file),
                    let swatch = FabricSwatch.fromImage(
                        image.rgba, width: image.width, height: image.height, meters: meters)
                {
                    finishing.upholstery = swatch
                    fabricColor = FinishColorSampler.swatchColor(
                        image.rgba, width: image.width, height: image.height)
                } else {
                    sourceNotes.append("The page's swatch could not be read, so the model keeps its fabric.")
                }
            case .photo(let file):
                if let image = FinishImage.read(file),
                    let color = FinishColorSampler.fabricColor(
                        inPhoto: image.rgba, width: image.width, height: image.height)
                {
                    finishing.upholstery = FabricSwatch.woven(color)
                    fabricColor = color
                } else {
                    sourceNotes.append("The photo of the fabric could not be read, so the model keeps its fabric.")
                }
            case nil: break
            }
            // A work folder deleted meanwhile (the run was abandoned) is not made again.
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: workFolder.path, isDirectory: &isFolder), isFolder.boolValue
            else { return .failure(.canceled) }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            } catch {
                return .failure(.failed("Its folder could not be made: \(error.localizedDescription)"))
            }
            do throws(PieceFinishError) {
                let workingResult = try PieceFinisher.finish(
                    modelAt: working, request: finishing, to: folder.appending(path: "working.usdz"))
                if cancellation.isCanceled { return .failure(.canceled) }
                var notes = sourceNotes + workingResult.notes
                var fullURL: URL?
                if let full {
                    // A full model that cannot be finished is left out rather than shown unlike the working one.
                    do throws(PieceFinishError) {
                        let fullResult = try PieceFinisher.finish(
                            modelAt: full, request: finishing, to: folder.appending(path: "full.usdz"))
                        // Its own split found other parts than the working model's: left out, and said (decision 563).
                        if fullResult.recolored == workingResult.recolored {
                            fullURL = fullResult.url
                        } else {
                            notes.append(
                                "The full-detail model was left out: its parts were found unlike the working model's, "
                                    + "so its finish would differ.")
                        }
                    } catch {
                        if error == .canceled { return .failure(.canceled) }
                        notes.append("The full-detail model was left out: \(error.description)")
                    }
                }
                return .success(
                    FinishedModel(
                        working: workingResult.url, full: fullURL, mirrored: workingResult.mirrored, notes: notes,
                        recolored: workingResult.recolored,
                        fabricColor: workingResult.recolored.contains(.upholstery) ? fabricColor : nil))
            } catch {
                return .failure(error == .canceled ? .canceled : .failed(error.description))
            }
        }
    }
#endif
