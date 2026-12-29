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
        let pollInterval: Duration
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

        /// Uploads a file to Tripo's files endpoint and returns its file token. `what` names it in the refusal of an
        /// upload that takes too long, which comes before any task and so charges nothing (decision 1901).
        func upload(_ data: Data, filename: String, mime: String, key: String, what: String = "photo")
            async throws(GenerationError) -> String
        {
            let boundary = "DrawingRoom-\(UUID().uuidString)"
            var body = Data()
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(
                Data(
                    "Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(mime)\r\n\r\n"
                        .utf8))
            body.append(data)
            body.append(Data("\r\n--\(boundary)--\r\n".utf8))
            let upload: [String: Any]
            do throws(GenerationError) {
                upload = try await send(
                    HTTPRequest(
                        url: Self.baseURL.appending(path: "files"), method: "POST",
                        headers: ["Content-Type": "multipart/form-data; boundary=\(boundary)"], body: body),
                    key: key)
            } catch {
                guard error == .timedOut else { throw error }
                throw .rejected(code: -1, message: "The \(what) took too long to send.")
            }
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

        /// Polls the task until it ends; its `data` once it succeeds. A check whose failure may pass
        /// (`RequestFailure.isTransient`) is made again until the timeout, which is then what ends the wait: the task may
        /// still finish, and a dropped connection must not lose what was paid for (decision 1421).
        func poll(_ task: SubmittedGeneration, progress: @escaping @Sendable (GenerationProgress) -> Void)
            async throws(GenerationError) -> [String: Any]
        {
            guard PendingGeneration.isValidTaskID(task.taskID) else { throw .ended(status: "unknown") }
            let key = try await self.key()
            // A clock that stops while the Mac sleeps, so a lid closed past the timeout does not end the wait on waking.
            let started = SuspendingClock.now
            let url = Self.baseURL.appending(path: "tasks/\(task.taskID)")
            var lastFraction = -1.0
            while true {
                if Task.isCancelled { throw .canceled }
                var answer: [String: Any]?
                do throws(RequestFailure) {
                    answer = try await exchange(HTTPRequest(url: url), key: key)
                } catch {
                    guard error.isTransient else { throw Self.checkFailure(error.error) }
                }
                if let answer {
                    let state = try Self.state(in: answer)
                    if state.status == "success" {
                        progress(GenerationProgress(fraction: 1, status: state.status))
                        return state.data
                    }
                    if state.fraction != lastFraction {
                        lastFraction = state.fraction
                        progress(GenerationProgress(fraction: state.fraction, status: state.status))
                    }
                }
                if SuspendingClock.now - started > timeout { throw .timedOut }
                do {
                    try await Task.sleep(for: pollInterval)
                } catch {
                    throw .canceled
                }
            }
        }

        /// `error` as a status check's: a refusal of the check is not one of the task, which Tripo accepted (decision
        /// 1491).
        private static func checkFailure(_ error: GenerationError) -> GenerationError {
            if case .rejected(let code, let message) = error { return .checkFailed(code: code, message: message) }
            return error
        }

        /// What a status answer says of its task, which runs or has succeeded; one that ended otherwise, whose files
        /// are gone or that cannot be read throws.
        private static func state(in answer: [String: Any]) throws(GenerationError)
            -> (status: String, fraction: Double, data: [String: Any])
        {
            guard let data = answer["data"] as? [String: Any] else {
                throw .checkFailed(
                    code: -1, message: "The task's status could not be read: Tripo's answer has no `data`.")
            }
            if data["files_expired"] as? Bool == true { throw .expired }
            guard let status = (data["status"] as? String)?.lowercased() else {
                throw .checkFailed(
                    code: -1, message: "The task's status could not be read: Tripo's answer has no `data.status`.")
            }
            if ["failed", "cancelled", "canceled", "banned", "expired"].contains(status) {
                throw .ended(status: status)
            }
            let percent = (data["progress"] as? NSNumber)?.doubleValue ?? 0
            return (status, max(0, min(0.99, percent / 100)), data)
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
                try await downloadRetrying(url, to: file, maximumBytes: Self.maximumModelBytes)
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

        /// How often a finished task's file is asked for in all, as long between tries as between status checks
        /// (decisions 1421 and 1490).
        static let downloadTries = 3

        /// Downloads a finished task's file, trying again after a failure that may pass, `downloadTries` times in all.
        /// Its address is signed, so the key is not sent with it.
        func downloadRetrying(_ url: URL, to file: URL, maximumBytes: Int64) async throws(TransportError) {
            for _ in 1..<Self.downloadTries {
                do throws(TransportError) {
                    return try await transport.download(url, to: file, maximumBytes: maximumBytes) { _ in }
                } catch {
                    guard Self.isTransient(error) else { throw error }
                }
                do {
                    try await Task.sleep(for: pollInterval)
                } catch {
                    throw .canceled
                }
            }
            try await transport.download(url, to: file, maximumBytes: maximumBytes) { _ in }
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

        /// Why a request to Tripo failed, and whether that may pass: it could not reach Tripo, took too long, or was
        /// answered with a 429 or a 5xx, which say nothing about the task asked after (decision 1421).
        struct RequestFailure: Error {
            var error: GenerationError
            var isTransient = false
        }

        /// Whether a request answered with `status` may be answered otherwise a little later.
        static func isTransient(status: Int) -> Bool { status == 429 || (500..<600).contains(status) }

        /// Whether a request or download that failed this way may succeed a little later.
        static func isTransient(_ error: TransportError) -> Bool {
            switch error {
            case .unreachable, .timedOut: true
            case .status(let status): isTransient(status: status)
            case .tooLarge, .canceled: false
            }
        }

        /// `exchange`, for every request but a status check: its caller never makes it again, whatever the failure.
        func send(_ request: HTTPRequest, key: String, answerMayBeLost: Bool = false)
            async throws(GenerationError) -> [String: Any]
        {
            do throws(RequestFailure) {
                return try await exchange(request, key: key, answerMayBeLost: answerMayBeLost)
            } catch {
                throw error.error
            }
        }

        /// Sends `request` with the key, waiting once after a 429 (`retryDelay`); a non-zero `code` or a status other
        /// than 2xx is `.rejected` with Tripo's message, the key removed from it. With `answerMayBeLost`, a transport
        /// failure, timeout or cancel once the request may have left, or a status outside 2xx and 4xx without
        /// Tripo's own non-zero `code`, is `.outcomeUnknown`, since the service may have acted on it, and a refusal
        /// with `busyCode` is `.busy`: only a request to create a task passes it, so nothing was charged.
        private func exchange(_ request: HTTPRequest, key: String, answerMayBeLost: Bool = false)
            async throws(RequestFailure) -> [String: Any]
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
                        throw RequestFailure(error: .outcomeUnknown(Self.redacted(error.description, key: key)))
                    }
                    if error == .canceled { throw RequestFailure(error: .canceled) }
                    throw RequestFailure(
                        error: error == .timedOut
                            ? .timedOut : .rejected(code: -1, message: Self.redacted(error.description, key: key)),
                        isTransient: Self.isTransient(error))
                }
                if response.status == 429 && !waited {
                    waited = true
                    do {
                        try await Task.sleep(for: .seconds(Self.retryDelay(response.headers, now: clock())))
                    } catch {
                        throw RequestFailure(error: .canceled)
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
                    throw RequestFailure(
                        error: .outcomeUnknown("the service answered with status \(response.status)"))
                }
                // A create call answered 2xx without a code is not a refusal: it may name the task it started, and when
                // it does not, `createTask` counts it as charged (decision 1615).
                let isAccepted =
                    response.status == 200 || (answerMayBeLost && (200..<300).contains(response.status))
                let code = tripoCode ?? (isAccepted ? 0 : -1)
                guard (200..<300).contains(response.status), code == 0 else {
                    if answerMayBeLost, code == Self.busyCode { throw RequestFailure(error: .busy) }
                    let message =
                        object["message"] as? String ?? object["msg"] as? String ?? "status \(response.status)"
                    throw RequestFailure(
                        error: .rejected(
                            code: code == -1 ? response.status : code, message: Self.redacted(message, key: key)),
                        isTransient: Self.isTransient(status: response.status))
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
