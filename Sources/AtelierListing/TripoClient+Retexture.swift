#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation
    import ModelIO

    /// Tripo's texture task, `POST /v3/models/texture` (decision 568): the piece's original model stood up as the
    /// placing step stands it and sent as an OBJ (Tripo takes GLB, GLTF, FBX, OBJ or STL; Model I/O
    /// writes OBJ and keeps the texture coordinates), with the words for the fabric and the legs and, when there is one,
    /// the page's image of the fabric: a swatch as `style_image` beside the words, a photo of the product as `image`
    /// (the docs make `text` and `image` exclusive). Tripo keeps the frame of the model it is sent, so the result needs
    /// no turn of its own; the docs say so of a task's model, not of an uploaded one, and the turn and size are measured
    /// again in the placing step whatever it does.
    extension TripoClient: ModelRetexturing {
        /// What the paid spike was charged on 2026-12-09 (Tripo's docs give no number): 10 credits for `standard`, 20
        /// for `detailed`, at $0.01 a credit. The task's own `cost_amount` settles the ledger.
        public func estimate(_ quality: GenerationOptions.TextureQuality) -> Money {
            Money(amount: Decimal(string: quality == .detailed ? "0.20" : "0.10")!, currency: "USD")
        }

        /// The largest OBJ sent through the one-request upload; a larger model is refused before any money is
        /// reserved, not sent by Tripo's multi-part route, which this client does not use (decision 605).
        public static let maximumUploadModelBytes = 60 * 1024 * 1024

        public func checkUpload(_ model: URL) throws(GenerationError) {
            _ = try Self.uploadableModel(from: model)
        }

        public func submit(_ request: RetextureRequest) async throws(GenerationError) -> SubmittedGeneration {
            let model = try Self.uploadableModel(from: request.model)
            let key = try await self.key()
            let modelToken = try await upload(model, filename: "model.obj", mime: "model/obj", key: key)
            var prompt: [String: Any] = ["text": request.prompt.text]
            if let image = request.prompt.image {
                let photo = try Self.photo(at: image)
                let token = try await upload(photo.data, filename: "fabric.\(photo.ext)", mime: photo.mime, key: key)
                switch request.prompt.imageRole ?? .view {
                case .style: prompt["style_image"] = token
                case .view: prompt = ["image": token]
                }
            }
            let body: [String: Any] = [
                "input": modelToken, "texture_prompt": prompt, "texture_quality": request.quality.rawValue,
                "pbr": true,
            ]
            let encoded: Data
            do {
                encoded = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
            } catch {
                throw .rejected(code: -1, message: "The request could not be written.")
            }
            if Task.isCancelled { throw .canceled }
            // Once the create request is sent, only Tripo's own refusal is certain (decision 453).
            let created = try await send(
                HTTPRequest(
                    url: Self.baseURL.appending(path: "models/texture"), method: "POST",
                    headers: ["Content-Type": "application/json"], body: encoded),
                key: key, answerMayBeLost: true)
            guard let taskID = (created["data"] as? [String: Any])?["task_id"] as? String,
                PendingGeneration.isValidTaskID(taskID)
            else {
                throw .outcomeUnknown("Tripo accepted the request but named no task")
            }
            return SubmittedGeneration(taskID: taskID, submittedAt: clock())
        }

        public func waitForRetexture(
            _ task: SubmittedGeneration, into folder: URL, progress: @escaping @Sendable (GenerationProgress) -> Void
        ) async throws(GenerationError) -> GeneratedModel {
            let data = try await poll(task, progress: progress)
            return try await download(
                task: task, data: data, into: folder, fallbackCost: estimate(.standard),
                detailedCost: estimate(.detailed), frontTurnDegrees: 0)
        }

        /// The model at `url` stood up as `PieceModelNormalizer` stands it at no turn (Y up, meters, centered on the
        /// floor) and written as OBJ by Model I/O; refused when it cannot be, or is over `limit` bytes.
        static func uploadableModel(from url: URL, limit: Int = maximumUploadModelBytes) throws(GenerationError)
            -> Data
        {
            let folder = FileManager.default.temporaryDirectory
                .appending(path: "DrawingRoom-retexture-\(UUID().uuidString)", directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            } catch {
                throw .rejected(code: -1, message: "The model could not be written for upload.")
            }
            let upright = folder.appending(path: "upright.usdz")
            do {
                _ = try PieceModelNormalizer.write(modelAt: url, turnedBy: 0, to: upright)
            } catch {
                throw .rejected(code: -1, message: "The model could not be read: \(error.description)")
            }
            let obj = folder.appending(path: "model.obj")
            let asset = MDLAsset(url: upright)
            guard MDLAsset.canExportFileExtension("obj"), asset.count > 0 else {
                throw .rejected(code: -1, message: "The model could not be written as OBJ for upload.")
            }
            do {
                try asset.export(to: obj)
            } catch {
                throw .rejected(
                    code: -1, message: "The model could not be written as OBJ: \(error.localizedDescription)")
            }
            guard let data = try? Data(contentsOf: obj), !data.isEmpty else {
                throw .rejected(code: -1, message: "The model could not be written as OBJ for upload.")
            }
            guard data.count <= limit else {
                let megabytes = Int((Double(data.count) / 1_048_576).rounded(.up))
                throw .rejected(
                    code: -1,
                    message:
                        "The model is \(megabytes) MB as OBJ, larger than the \(limit / 1_048_576) MB Drawing Room "
                        + "sends to Tripo, so it cannot be retextured. Nothing was charged.")
            }
            return data
        }
    }
#endif
