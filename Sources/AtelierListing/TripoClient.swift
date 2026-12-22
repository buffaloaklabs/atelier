#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// Tripo's image-to-model API (decision 443): the photo uploaded (P7), the model H3.1 with texture and PBR at full
    /// resolution, the task polled until it ends, and its model downloaded at once, since Tripo deletes outputs after
    /// seven days. Tripo has no cancel (P8). The key is read from the Keychain for each submit and wait, sent only in the
    /// `Authorization` header, and appears in no error, log or file.
    public struct TripoClient: ModelGenerating {
        public static let baseURL = URL(string: "https://openapi.tripo3d.ai/v3")!
        public static let modelVersion = "v3.1-20260211"
        public static let maximumPhotoBytes = 20 * 1024 * 1024
        /// Tripo's code for a task refused because the account runs as many as it may: "You have exceeded the limit of
        /// generation" (decision 1341).
        static let busyCode = 2000
        public static let maximumModelBytes: Int64 = 300 * 1024 * 1024

        public let service = "tripo"
        /// The model that edits a photo (`TripoClient+ImageEdit`; decision 1338).
        public let editModel: EditModel
        let transport: any HTTPTransport
        private let secrets: any SecretStore
        private let pollInterval: Duration
        private let timeout: Duration
        let clock: @Sendable () -> Date

        public init(
            transport: any HTTPTransport, secrets: any SecretStore,
            pollInterval: Duration = .seconds(5), timeout: Duration = .seconds(1200),
            editModel: EditModel = TripoClient.editModel, clock: @escaping @Sendable () -> Date = { Date() }
        ) {
            self.editModel = editModel
            self.transport = transport
            self.secrets = secrets
            self.pollInterval = pollInterval
            self.timeout = timeout
            self.clock = clock
        }

        /// Over the live network, with the key in `secrets`: the Keychain unless given (decision 447).
        public static func live(
            secrets: any SecretStore = KeychainSecretStore(), editModel: EditModel = TripoClient.editModel
        ) -> TripoClient {
            TripoClient(transport: URLSessionTransport(), secrets: secrets, editModel: editModel)
        }

        public func estimate(_ options: GenerationOptions) -> Money {
            Money(amount: Decimal(string: options.textureQuality == .detailed ? "0.40" : "0.30")!, currency: "USD")
        }

        // MARK: Submitting

        public func submit(photo: URL, options: GenerationOptions) async throws(GenerationError) -> SubmittedGeneration
        {
            let image = try Self.photo(at: photo)
            let key = try await self.key()
            let token = try await upload(image.data, filename: "photo.\(image.ext)", mime: image.mime, key: key)
            let request: [String: Any] = [
                "input": token, "model": Self.modelVersion, "texture": true, "pbr": true,
                "texture_quality": options.textureQuality.rawValue, "delight": options.delight,
            ]
            return try await createTask("generation/image-to-model", request: request, key: key)
        }

        /// Asks Tripo to create the task at `path`, from which it is charged: the step every paid task shares.
        func createTask(_ path: String, request: [String: Any], key: String) async throws(GenerationError)
            -> SubmittedGeneration
        {
            let encoded: Data
            do {
                encoded = try JSONSerialization.data(withJSONObject: request, options: [.sortedKeys])
            } catch {
                throw .rejected(code: -1, message: "The request could not be written.")
            }
            // A cancel before the create request leaves charges nothing.
            if Task.isCancelled { throw .canceled }
            // Once the create request is sent, only Tripo's own refusal is certain: a lost answer may hide an accepted,
            // charged task (decision 453).
            let created = try await send(
                HTTPRequest(
                    url: Self.baseURL.appending(path: path), method: "POST",
                    headers: ["Content-Type": "application/json"], body: encoded),
                key: key, answerMayBeLost: true)
            guard let taskID = (created["data"] as? [String: Any])?["task_id"] as? String,
                PendingGeneration.isValidTaskID(taskID)
            else {
                throw .outcomeUnknown("Tripo accepted the request but named no task: its answer has no `data.task_id`")
            }
            return SubmittedGeneration(taskID: taskID, submittedAt: clock())
        }

        /// Uploads a file to Tripo's files endpoint and returns its file token.
        func upload(_ data: Data, filename: String, mime: String, key: String) async throws(GenerationError) -> String {
            let boundary = "DrawingRoom-\(UUID().uuidString)"
            var body = Data()
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(
                Data(
                    "Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(mime)\r\n\r\n"
                        .utf8))
            body.append(data)
            body.append(Data("\r\n--\(boundary)--\r\n".utf8))
            let upload = try await send(
                HTTPRequest(
                    url: Self.baseURL.appending(path: "files"), method: "POST",
                    headers: ["Content-Type": "multipart/form-data; boundary=\(boundary)"], body: body),
                key: key)
            guard let token = (upload["data"] as? [String: Any])?["file_token"] as? String, !token.isEmpty else {
                throw .rejected(
                    code: -1, message: "The upload gave no file token: Tripo's answer has no `data.file_token`.")
            }
            return token
        }

        // MARK: Waiting

        public func wait(
            for task: SubmittedGeneration, into folder: URL,
            progress: @escaping @Sendable (GenerationProgress) -> Void
        ) async throws(GenerationError) -> GeneratedModel {
            let data = try await poll(task, progress: progress)
            return try await download(
                task: task, data: data, into: folder, fallbackCost: estimate(GenerationOptions()),
                detailedCost: estimate(GenerationOptions(textureQuality: .detailed)), frontTurnDegrees: 270)
        }

        /// Polls the task until it ends; its `data` once it succeeds.
        func poll(_ task: SubmittedGeneration, progress: @escaping @Sendable (GenerationProgress) -> Void)
            async throws(GenerationError) -> [String: Any]
        {
            guard PendingGeneration.isValidTaskID(task.taskID) else { throw .ended(status: "unknown") }
            let key = try await self.key()
            let started = ContinuousClock.now
            let url = Self.baseURL.appending(path: "tasks/\(task.taskID)")
            var lastFraction = -1.0
            while true {
                if Task.isCancelled { throw .canceled }
                let answer = try await send(HTTPRequest(url: url), key: key)
                guard let data = answer["data"] as? [String: Any] else {
                    throw .rejected(
                        code: -1, message: "The task's status could not be read: Tripo's answer has no `data`.")
                }
                if data["files_expired"] as? Bool == true { throw .expired }
                guard let status = (data["status"] as? String)?.lowercased() else {
                    throw .rejected(
                        code: -1, message: "The task's status could not be read: Tripo's answer has no `data.status`.")
                }
                let percent = (data["progress"] as? NSNumber)?.doubleValue ?? 0
                switch status {
                case "success":
                    progress(GenerationProgress(fraction: 1, status: "success"))
                    return data
                case "failed", "cancelled", "canceled", "banned", "expired":
                    throw .ended(status: status)
                default:
                    let fraction = max(0, min(0.99, percent / 100))
                    if fraction != lastFraction {
                        lastFraction = fraction
                        progress(GenerationProgress(fraction: fraction, status: status))
                    }
                }
                if ContinuousClock.now - started > timeout { throw .timedOut }
                do {
                    try await Task.sleep(for: pollInterval)
                } catch {
                    throw .canceled
                }
            }
        }

        /// Downloads a finished task's model into `folder`, its cost Tripo's own, else the estimate for its quality.
        func download(
            task: SubmittedGeneration, data: [String: Any], into folder: URL, fallbackCost: Money, detailedCost: Money,
            frontTurnDegrees: Double
        ) async throws(GenerationError) -> GeneratedModel {
            guard let output = data["output"] as? [String: Any], let link = output["model_url"] as? String,
                let url = URL(string: link), url.scheme == "https"
            else {
                throw .downloadFailed("the finished task names no model")
            }
            let file = folder.appending(path: "tripo.glb")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            } catch {
                throw .downloadFailed(error.localizedDescription)
            }
            do {
                // The model's address is signed; the key is not sent with it.
                try await transport.download(url, to: file, maximumBytes: Self.maximumModelBytes) { _ in }
            } catch {
                if error == .canceled { throw .canceled }
                throw .downloadFailed(error.description)
            }
            var cost = fallbackCost
            if let charged = Self.chargedCost(in: data) {
                cost = charged
            } else if let quality = (data["input"] as? [String: Any])?["texture_quality"] as? String,
                quality == "detailed"
            {
                cost = detailedCost
            }
            return GeneratedModel(file: file, taskID: task.taskID, cost: cost, frontTurnDegrees: frontTurnDegrees)
        }

        /// What Tripo says a finished task cost, its `cost_amount`; `nil` when it gives none, or one below zero.
        static func chargedCost(in data: [String: Any]) -> Money? {
            guard let text = data["cost_amount"] as? String ?? (data["cost_amount"] as? NSNumber)?.stringValue,
                let amount = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), amount >= 0
            else { return nil }
            let currency = (data["currency"] as? String).flatMap { Money.isCurrencyCode($0) ? $0 : nil } ?? "USD"
            return Money(amount: amount, currency: currency)
        }

        // MARK: Requests

        func key() async throws(GenerationError) -> String {
            do {
                return try secrets.secret(for: .tripo)
            } catch {
                throw .noKey(error)
            }
        }

        /// How long to wait after a 429, in seconds, from 1 to 60: its `Retry-After`, which a full category sends, else
        /// until its `X-RateLimit-Reset`, else 5 (decision 1341).
        static func retryDelay(_ headers: [String: String], now: Date) -> Double {
            func number(_ name: String) -> Double? {
                headers.first { $0.key.lowercased() == name }.flatMap { Double($0.value) }.flatMap {
                    $0.isFinite ? $0 : nil
                }
            }
            let seconds = number("retry-after") ?? number("x-ratelimit-reset").map { $0 - now.timeIntervalSince1970 }
            return max(1, min(60, seconds ?? 5))
        }

        /// Sends `request` with the key, waiting once after a 429 (`retryDelay`); a non-zero `code` or a status other
        /// than 2xx is `.rejected` with Tripo's message, the key removed from it. With `answerMayBeLost`, a transport
        /// failure, timeout or cancel once the request may have left, or a status outside 2xx and 4xx without
        /// Tripo's own non-zero `code`, is `.outcomeUnknown`, since the service may have acted on it, and a refusal
        /// with `busyCode` is `.busy`: only a request to create a task passes it, so nothing was charged.
        func send(_ request: HTTPRequest, key: String, answerMayBeLost: Bool = false)
            async throws(GenerationError) -> [String: Any]
        {
            var request = request
            request.headers["Authorization"] = "Bearer \(key)"
            var waited = false
            while true {
                let response: HTTPResponse
                do {
                    response = try await transport.data(for: request)
                } catch {
                    if answerMayBeLost {
                        throw .outcomeUnknown(Self.redacted(error.description, key: key))
                    }
                    if error == .canceled { throw .canceled }
                    if error == .timedOut { throw .timedOut }
                    throw .rejected(code: -1, message: Self.redacted(error.description, key: key))
                }
                if response.status == 429 && !waited {
                    waited = true
                    do {
                        try await Task.sleep(for: .seconds(Self.retryDelay(response.headers, now: clock())))
                    } catch {
                        throw .canceled
                    }
                    continue
                }
                let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] ?? [:]
                let tripoCode = (object["code"] as? NSNumber)?.intValue
                // On the create call only Tripo's own refusal, a 4xx (a 429 included) or a non-zero `code` in its
                // body, is certain; any other status, such as a gateway's 502 or 504 after the task was accepted, may
                // hide a charge (decision 453).
                if answerMayBeLost, !(200..<300).contains(response.status), !(400..<500).contains(response.status),
                    tripoCode == nil || tripoCode == 0
                {
                    throw .outcomeUnknown("the service answered with status \(response.status)")
                }
                let code = tripoCode ?? (response.status == 200 ? 0 : -1)
                guard (200..<300).contains(response.status), code == 0 else {
                    if answerMayBeLost, code == Self.busyCode { throw .busy }
                    let message =
                        object["message"] as? String ?? object["msg"] as? String ?? "status \(response.status)"
                    throw .rejected(
                        code: code == -1 ? response.status : code, message: Self.redacted(message, key: key))
                }
                return object
            }
        }

        static func redacted(_ text: String, key: String) -> String {
            key.count >= 4 ? text.replacingOccurrences(of: key, with: "[redacted]") : text
        }

        /// The photo's bytes, kind and extension: a JPEG or PNG of at most 20 MB, told by its first bytes. Any other
        /// image macOS can read (WebP, AVIF and HEIC, which image servers often send in place of a JPEG) is converted
        /// to a JPEG here, before upload (decision 458). A JPEG or PNG goes byte for byte unless its EXIF orientation
        /// is a turn: then it is converted too, upright, since Tripo's docs do not say it reads the tag (decision
        /// 1338).
        static func photo(at url: URL) throws(GenerationError) -> (data: Data, mime: String, ext: String) {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size > 0 else { throw .unsuitablePhoto("it could not be read") }
            guard size <= maximumPhotoBytes else { throw .unsuitablePhoto("it is larger than 20 MB") }
            guard let data = try? Data(contentsOf: url) else { throw .unsuitablePhoto("it could not be read") }
            if !isTurned(data) {
                if data.starts(with: [0xFF, 0xD8, 0xFF]) { return (data, "image/jpeg", "jpg") }
                if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return (data, "image/png", "png") }
            }
            guard let converted = jpeg(from: data) else {
                throw .unsuitablePhoto("it is not an image that can be read as a JPEG or PNG")
            }
            guard converted.count <= maximumPhotoBytes else { throw .unsuitablePhoto("it is larger than 20 MB") }
            return (converted, "image/jpeg", "jpg")
        }

        /// Whether the image's EXIF orientation says it is shown turned or mirrored from its stored pixels.
        private static func isTurned(_ data: Data) -> Bool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            return ((properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1) != 1
        }

        /// The first image in `data` as a JPEG, through ImageIO, its pixels turned upright by its EXIF orientation,
        /// which the JPEG does not carry; `nil` when it is not an image macOS reads.
        static func jpeg(from data: Data) -> Data? {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let image = uprightImage(source)
            else { return nil }
            let output = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(
                destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return output as Data
        }

        /// The source's first image at its full size, as it is shown: turned when its EXIF orientation says so.
        private static func uprightImage(_ source: CGImageSource) -> CGImage? {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            func number(_ key: CFString) -> Int? { (properties?[key] as? NSNumber)?.intValue }
            guard let orientation = number(kCGImagePropertyOrientation), orientation != 1 else {
                return CGImageSourceCreateImageAtIndex(source, 0, nil)
            }
            guard let width = number(kCGImagePropertyPixelWidth), let height = number(kCGImagePropertyPixelHeight)
            else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: max(width, height),
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
    }
#endif
