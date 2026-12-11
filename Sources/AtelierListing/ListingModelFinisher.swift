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
            let outcome = await Task.detached(priority: .userInitiated) {
                () -> Result<FinishedModel, ModelFinishError> in
                let folder = workFolder.appending(path: "finished-\(UUID().uuidString)", directoryHint: .isDirectory)
                var finishing = PieceFinishRequest(
                    mirror: request.mirror, frontTurnDegrees: request.frontTurnDegrees, legs: request.legs)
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
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                } catch {
                    return .failure(.failed("Its folder could not be made: \(error.localizedDescription)"))
                }
                do throws(PieceFinishError) {
                    let workingResult = try PieceFinisher.finish(
                        modelAt: working, request: finishing, to: folder.appending(path: "working.usdz"))
                    if Task.isCancelled { return .failure(.canceled) }
                    var notes = sourceNotes + workingResult.notes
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
                            working: workingResult.url, full: fullURL, mirrored: workingResult.mirrored, notes: notes,
                            recolored: workingResult.recolored,
                            fabricColor: workingResult.recolored.contains(.upholstery) ? fabricColor : nil))
                } catch {
                    return .failure(.failed(error.description))
                }
            }.value
            return try outcome.get()
        }
    }
#endif
