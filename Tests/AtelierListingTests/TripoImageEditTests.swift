#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation
    import ImageIO
    import Synchronization
    import Testing
    import UniformTypeIdentifiers

    @testable import AtelierListing

    /// `TripoClient`'s image-to-image task over `StandInTransport` and `InMemorySecretStore`: made-up answers, no call to
    /// Tripo or the Keychain (decision 1338).
    @Suite(.serialized)
    final class TripoImageEditTests {
        private static let responses = repoRoot.appending(path: "Tests/AtelierListingTests/Resources/tripo")
        private static let files = TripoClient.baseURL.appending(path: "files").absoluteString
        private static let create = TripoClient.baseURL.appending(path: "generation/image-to-image").absoluteString
        private static let task = TripoClient.baseURL.appending(path: "tasks/made-up-edit-0001").absoluteString
        private static let image =
            "https://downloads.example.com/made-up-edit-0001/image.jpeg?signature=made-up-signature"
        private static let submitted = SubmittedGeneration(taskID: "made-up-edit-0001", submittedAt: Date())

        private let folder: URL

        init() throws {
            folder = try temporaryDirectory()
        }

        deinit {
            try? FileManager.default.removeItem(at: folder)
        }

        private static func response(_ name: String) -> StandInTransport.Stub {
            .file(responses.appending(path: "\(name).json"))
        }

        /// A finished task whose `data` holds `fields` besides its status.
        private static func finished(_ fields: String) -> StandInTransport.Stub {
            .body(Data(#"{"code": 0, "data": {"status": "success", \#(fields)}}"#.utf8))
        }

        private func client(
            _ transport: any HTTPTransport, model: TripoClient.EditModel = TripoClient.editModel,
            pollInterval: Duration = .milliseconds(10), timeout: Duration = .seconds(5)
        ) -> TripoClient {
            TripoClient(
                transport: transport, secrets: InMemorySecretStore.withMadeUpKey(), pollInterval: pollInterval,
                timeout: timeout, editModel: model)
        }

        private func photo() throws -> URL {
            let url = folder.appending(path: "photo.png")
            try SyntheticGLB.png(red: 240, green: 240, blue: 240).write(to: url)
            return url
        }

        private static func png() -> Data { SyntheticGLB.png(red: 200, green: 180, blue: 160, side: 8) }

        /// A made-up image of 8 by 8 pixels as a JPEG, which Tripo may return.
        private static func jpeg() throws -> Data { try #require(TripoClient.jpeg(from: png())) }

        private func body(_ transport: StandInTransport) throws -> [String: Any] {
            let request = try #require(transport.requests.last { $0.url.absoluteString == Self.create })
            #expect(request.method == "POST")
            return try JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any] ?? [:]
        }

        private func failure(_ work: () async throws(GenerationError) -> Void) async -> GenerationError? {
            do throws(GenerationError) {
                try await work()
                Issue.record("expected a failure")
                return nil
            } catch {
                return error
            }
        }

        // MARK: Submitting

        @Test func theEditRequestNamesTheTokenThePromptAndTheModel() async throws {
            let transport = StandInTransport([
                Self.files: Self.response("upload"), Self.create: Self.response("edit-create"),
            ])
            let task = try await client(transport).submit(photo: try photo(), instruction: "Remove the books.")
            #expect(task.taskID == "made-up-edit-0001")
            #expect(transport.requests.map(\.url.absoluteString) == [Self.files, Self.create])
            #expect(
                try body(transport) as? [String: String] == [
                    "input": "file_made-up-0001", "prompt": "Remove the books.", "model": "seedream_v5",
                    "size": "2048x2048",
                ])
        }

        /// Every model has its documented price at the size and quality sent: `medium` costs what `low` does, and
        /// `seedream_v5` refuses the field.
        @Test func eachModelIsSentAtItsDocumentedPrice() async throws {
            let prices = Dictionary(
                uniqueKeysWithValues: TripoClient.EditModel.allCases.map { ($0.rawValue, $0.price.words) })
            #expect(
                prices == [
                    "seedream_v5": "$0.05", "chat_image_2": "$0.10", "chat_image_2.5_flare": "$0.10",
                    "chat_image_2.5_sunburst": "$0.10",
                ])
            #expect(TripoClient.EditModel(rawValue: "chat_image_1.5") == nil)
            for model in TripoClient.EditModel.allCases {
                let transport = StandInTransport([
                    Self.files: Self.response("upload"), Self.create: Self.response("edit-create"),
                ])
                let client = client(transport, model: model)
                #expect(client.model == model.rawValue && client.estimate() == model.price)
                _ = try await client.submit(photo: try photo(), instruction: "Remove the books.")
                let body = try body(transport)
                #expect(body["model"] as? String == model.rawValue)
                #expect(body["quality"] as? String == (model == .seedreamV5 ? nil : "medium"))
            }
        }

        /// A wide, a tall, a square and two extreme photos: the size asked for keeps the photo's shape, or the longest
        /// the model makes, inside every limit Tripo documents.
        @Test(arguments: [
            (3000, 2000, "2508x1672", "2048x1376"), (2000, 3000, "1672x2508", "1376x2048"),
            (1200, 1200, "2048x2048", "2048x2048"), (1920, 1080, "2730x1536", "2048x1152"),
            (20000, 100, "8192x512", "2048x688"), (100, 20000, "512x8192", "688x2048"),
        ])
        func theSizeKeepsThePhotosShape(width: Int, height: Int, seedream: String, chatImage: String) {
            for model in TripoClient.EditModel.allCases {
                let size = model.size(forWidth: width, height: height)
                let long = max(size.width, size.height)
                let short = min(size.width, size.height)
                #expect("\(size.width)x\(size.height)" == (model == .seedreamV5 ? seedream : chatImage))
                if model == .seedreamV5 {
                    #expect((3_690_000...10_400_000).contains(long * short) && long <= 16 * short)
                } else {
                    #expect(long <= 2048 && long.isMultiple(of: 16) && short.isMultiple(of: 16))
                    #expect(long <= 3 * short && (655_360...8_294_400).contains(long * short))
                }
            }
        }

        /// The limits hold for every shape, not only the ones above.
        @Test func noShapeLeavesTheLimits() {
            for height in stride(from: 40, through: 4000, by: 7) {
                let seedream = TripoClient.EditModel.seedreamV5.size(forWidth: 1000, height: height)
                let area = seedream.width * seedream.height
                #expect((3_690_000...10_400_000).contains(area), "\(height): \(seedream)")
                #expect(max(seedream.width, seedream.height) <= 16 * min(seedream.width, seedream.height))
                let chat = TripoClient.EditModel.chatImage25Sunburst.size(forWidth: 1000, height: height)
                #expect(chat.width.isMultiple(of: 16) && chat.height.isMultiple(of: 16))
                #expect(max(chat.width, chat.height) <= min(2048, 3 * min(chat.width, chat.height)))
                #expect((655_360...8_294_400).contains(chat.width * chat.height))
            }
        }

        /// A photo stored on its side and turned by its EXIF orientation is asked for as it is shown.
        @Test func theSizeIsTheShownPhotosNotTheStoredOnes() async throws {
            let context = try #require(
                CGContext(
                    data: nil, width: 30, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            let turned = folder.appending(path: "turned.jpg")
            let destination = try #require(
                CGImageDestinationCreateWithURL(turned as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(
                destination, try #require(context.makeImage()), [kCGImagePropertyOrientation: 6] as CFDictionary)
            #expect(CGImageDestinationFinalize(destination))
            let transport = StandInTransport([
                Self.files: Self.response("upload"), Self.create: Self.response("edit-create"),
            ])
            _ = try await client(transport).submit(photo: turned, instruction: "Remove the books.")
            #expect(try body(transport)["size"] as? String == "1672x2508")
        }

        @Test func theKeyIsSentOnlyToTripoAndNeverWithTheImagesAddress() async throws {
            let transport = StandInTransport([
                Self.files: Self.response("upload"), Self.create: Self.response("edit-create"),
                Self.task: Self.response("edit-success"), Self.image: .body(try Self.jpeg()),
            ])
            let client = client(transport)
            let task = try await client.submit(photo: try photo(), instruction: "Remove the books.")
            _ = try await client.waitForEdit(task, into: folder.appending(path: "out"))
            let requests = transport.requests
            #expect(requests.map(\.url.absoluteString) == [Self.files, Self.create, Self.task, Self.image])
            #expect(requests.dropLast().allSatisfy { $0.headers["Authorization"] == "Bearer made-up-key" })
            #expect(requests.last?.headers["Authorization"] == nil)
        }

        @Test func aLostCreateAnswerIsOutcomeUnknown() async throws {
            let photo = try photo()
            let answers: [StandInTransport.Stub] = [
                .failure(.unreachable("made-up reset")), .failure(.timedOut), .failure(.canceled),
                .body(Data("<html>Bad Gateway</html>".utf8), status: 502),
            ]
            for answer in answers {
                let transport = StandInTransport([Self.files: Self.response("upload"), Self.create: answer])
                let error = await failure { () throws(GenerationError) in
                    _ = try await client(transport).submit(photo: photo, instruction: "Remove the books.")
                }
                #expect(error?.wasCharged == true, "\(String(describing: error))")
                #expect(transport.requests.map(\.url.absoluteString) == [Self.files, Self.create])
            }
            let silent = StandInTransport([
                Self.files: Self.response("upload"), Self.create: .body(Data(#"{"code": 0, "data": {}}"#.utf8)),
            ])
            let error = await failure { () throws(GenerationError) in
                _ = try await client(silent).submit(photo: photo, instruction: "Remove the books.")
            }
            guard case .outcomeUnknown(let reason) = error else {
                Issue.record("expected an unknown outcome, got \(String(describing: error))")
                return
            }
            #expect(reason.contains("task_id"))
        }

        /// Answers the upload, then holds the create request until its task is canceled, as a live request would be.
        private struct HoldingTransport: HTTPTransport {
            let upload: Data
            let holds: String
            let began: @Sendable () -> Void

            func data(for request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
                guard request.url.absoluteString == holds else { return HTTPResponse(status: 200, body: upload) }
                began()
                while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
                throw .canceled
            }

            func download(
                _ url: URL, to file: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void
            ) async throws(TransportError) {
                throw .unreachable("not stubbed")
            }
        }

        /// A cancel during the create request may leave a charged task, so it is never `.canceled`, which would release
        /// the reservation; a cancel during the upload, which is free, is.
        /// Tripo's edits are larger than their photos (decision 1340): one at the size the trial gave, filled with noise
        /// so its PNG is as large as such an image gets, keeps its size and is small enough to generate from.
        @Test func anEditLargerThanItsPhotoCanBeGeneratedFrom() async throws {
            let (width, height) = (2364, 1773)
            var random = SystemRandomNumberGenerator()
            var pixels = Data(capacity: width * height * 4)
            for _ in 0..<(width * height / 2) {
                withUnsafeBytes(of: random.next()) { pixels.append(contentsOf: $0) }
            }
            let provider = try #require(CGDataProvider(data: pixels as CFData))
            let noise = try #require(
                CGImage(
                    width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                    decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            let sent = folder.appending(path: "sent.png")
            let destination = try #require(
                CGImageDestinationCreateWithURL(sent as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, noise, nil)
            #expect(CGImageDestinationFinalize(destination))
            let transport = StandInTransport([
                Self.task: Self.response("edit-success"), Self.image: .file(sent),
                Self.files: Self.response("upload"),
                TripoClient.baseURL.appending(path: "generation/image-to-model").absoluteString:
                    Self.response("create"),
            ])
            let edited = try await client(transport).waitForEdit(Self.submitted, into: folder)
            let size = try #require(VisionSubjectIsolator.uprightSize(edited.file))
            #expect(size.width == width && size.height == height)
            let bytes = try Data(contentsOf: edited.file)
            #expect(bytes.count > 10_000_000 && bytes.count <= TripoClient.maximumPhotoBytes)
            _ = try await client(transport).submit(photo: edited.file, options: GenerationOptions())
            let upload = try #require(transport.requests.first { $0.url.absoluteString == Self.files }?.body)
            #expect(upload.range(of: bytes) != nil)
        }

        /// A second edit while one runs is refused with code 2000, which is free (decision 1341).
        @Test func aBusyAccountRefusesAnEditForNothing() async throws {
            let photo = try photo()
            let transport = StandInTransport([
                Self.files: Self.response("upload"),
                Self.create: .body(
                    Data(#"{"code": 2000, "message": "You have exceeded the limit of generation"}"#.utf8), status: 400),
            ])
            let error = await failure { () throws(GenerationError) in
                _ = try await client(transport).submit(photo: photo, instruction: "Remove the books.")
            }
            #expect(error == .busy)
        }

        @Test(arguments: [true, false])
        func aCancelIsUnknownOnlyOnceTheCreateRequestMayHaveLeft(duringCreate: Bool) async throws {
            let (begun, began) = AsyncStream.makeStream(of: Void.self)
            let transport = HoldingTransport(
                upload: try Data(contentsOf: Self.responses.appending(path: "upload.json")),
                holds: duringCreate ? Self.create : Self.files, began: { began.finish() })
            let client = client(transport)
            let photo = try photo()
            let editing = Task { () -> GenerationError? in
                do throws(GenerationError) {
                    _ = try await client.submit(photo: photo, instruction: "Remove the books.")
                    return nil
                } catch {
                    return error
                }
            }
            for await _ in begun {}
            editing.cancel()
            let error = await editing.value
            if duringCreate {
                guard case .outcomeUnknown = error else {
                    Issue.record("expected an unknown outcome, got \(String(describing: error))")
                    return
                }
            } else {
                #expect(error == .canceled)
            }
        }

        // MARK: Waiting

        /// Whatever format Tripo sends, the file is a PNG.
        @Test(arguments: [true, false])
        func aFinishedEditIsWrittenAsAPNG(sentAsJPEG: Bool) async throws {
            let transport = StandInTransport(sequences: [
                Self.task: [Self.response("edit-running"), Self.response("edit-success")],
                Self.image: [.body(sentAsJPEG ? try Self.jpeg() : Self.png())],
            ])
            let out = folder.appending(path: "out")
            let edited = try await client(transport).waitForEdit(Self.submitted, into: out)
            #expect(edited.file == out.appending(path: "edited.png") && edited.taskID == "made-up-edit-0001")
            let source = try #require(CGImageSourceCreateWithURL(edited.file as CFURL, nil))
            #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == 8 && image.height == 8)
            #expect(try FileManager.default.contentsOfDirectory(atPath: out.path) == ["edited.png"])
        }

        @Test(arguments: [
            (
                #""cost_amount": "0.04", "currency": "USD", "credits_consumed": 9.0,"#, "$0.04",
                EditedPhoto.CostSource.amount
            ),
            (#""cost_amount": "0.00", "currency": "USD","#, "$0.00", EditedPhoto.CostSource.amount),
            (#""cost_amount": 0.04,"#, "$0.04", EditedPhoto.CostSource.amount),
            (#""cost_amount": "-0.04","#, "$0.10", EditedPhoto.CostSource.estimate),
            (#""credits_consumed": 4.0,"#, "$0.04", EditedPhoto.CostSource.credits),
            (#""credits_consumed": 0,"#, "$0.00", EditedPhoto.CostSource.credits),
            ("", "$0.10", EditedPhoto.CostSource.estimate),
        ])
        func theTasksCostAmountSettlesElseTheEstimate(
            fields: String, cost: String, source: EditedPhoto.CostSource
        ) async throws {
            let transport = StandInTransport([
                Self.task: Self.finished(#"\#(fields) "output": {"generated_image_url": "\#(Self.image)"}"#),
                Self.image: .body(Self.png()),
            ])
            let edited = try await client(transport, model: .chatImage25Sunburst)
                .waitForEdit(Self.submitted, into: folder)
            #expect(edited.cost.words == cost && edited.costSource == source)
        }

        /// A result that is not an image at an https address under 20 MB is refused with a sentence that names what is
        /// wrong and never holds the key or the signed address; no file is left.
        @Test(arguments: [
            ("an http address", "not an https address"), ("an HTML body", "not an image"),
            ("a body over 20 MB", "20 MB"), ("no address", "`output.generated_image_url`"),
        ])
        func anUnusableEditResultIsRefused(result: String, says: String) async throws {
            var task = Self.response("edit-success")
            var image = StandInTransport.Stub.body(Self.png())
            switch result {
            case "an http address":
                task = Self.finished(
                    #""output": {"generated_image_url": "http://downloads.example.com/a.png?signature=made-up-signature"}"#
                )
            case "an HTML body": image = .body(Data("<html>made-up page</html>".utf8))
            case "a body over 20 MB": image = .declaring(length: TripoClient.maximumEditBytes + 1)
            default: task = Self.finished(#""output": {}"#)
            }
            let transport = StandInTransport([Self.task: task, Self.image: image])
            let out = folder.appending(path: "out")
            let error = await failure { () throws(GenerationError) in
                _ = try await client(transport).waitForEdit(Self.submitted, into: out)
            }
            guard case .downloadFailed(let reason) = error else {
                Issue.record("expected a failed download, got \(String(describing: error))")
                return
            }
            #expect(reason.contains(says), "\(reason)")
            #expect(!reason.contains("made-up-signature") && !reason.contains("made-up-key"))
            #expect(((try? FileManager.default.contentsOfDirectory(atPath: out.path)) ?? []).isEmpty)
        }

        /// A transport's own words may repeat the address it was given.
        @Test func aFailedDownloadNeverShowsTheSignedAddress() async throws {
            let transport = StandInTransport([
                Self.task: Self.response("edit-success"),
                Self.image: .failure(.unreachable("made-up reset for \(Self.image)")),
            ])
            let error = await failure { () throws(GenerationError) in
                _ = try await client(transport).waitForEdit(Self.submitted, into: folder)
            }
            guard case .downloadFailed(let reason) = error else {
                Issue.record("expected a failed download, got \(String(describing: error))")
                return
            }
            #expect(reason.contains("made-up reset") && !reason.contains("made-up-signature"))
        }

        @Test func aStatusAnswerWithoutAStatusNamesTheMissingField() async throws {
            for (body, field) in [(#"{"code": 0}"#, "`data`"), (#"{"code": 0, "data": {}}"#, "`data.status`")] {
                let transport = StandInTransport([Self.task: .body(Data(body.utf8))])
                let error = await failure { () throws(GenerationError) in
                    _ = try await client(transport).waitForEdit(Self.submitted, into: folder)
                }
                #expect(error?.description.contains(field) == true, "\(String(describing: error))")
            }
        }

        @Test func aFailedTaskIsEnded() async throws {
            let transport = StandInTransport([Self.task: Self.response("edit-failed")])
            let error = await failure { () throws(GenerationError) in
                _ = try await client(transport).waitForEdit(Self.submitted, into: folder)
            }
            #expect(error == .ended(status: "failed"))
        }

        // MARK: Passing failures

        /// Failures that say nothing about the task or the image: the next try may succeed (decision 1421).
        private static let passing: [StandInTransport.Stub] = [
            .failure(.unreachable("made-up reset")), .failure(.timedOut),
            .body(Data("<html>Bad Gateway</html>".utf8), status: 502),
            .body(Data(#"{"code": 1000, "message": "Made-up server error"}"#.utf8), status: 500),
        ]

        /// The answers to a whole paid edit, the status checks and the downloads as given.
        private func paidEdit(
            checks: [StandInTransport.Stub], downloads: [StandInTransport.Stub]
        ) -> StandInTransport {
            StandInTransport(sequences: [
                Self.files: [Self.response("upload")], Self.create: [Self.response("edit-create")],
                Self.task: checks, Self.image: downloads,
            ])
        }

        private func run(_ client: TripoClient, spending: StandInSpending) async throws -> EditedPhoto {
            let photo = try photo()
            // A catalog of its own each time, so no run finds another's edit (decision 1791).
            let catalog = LocalProductCatalog(url: folder.appending(path: "catalog-\(UUID().uuidString)"))
            return try await PaidPhotoEdit.run(
                PaidPhotoEdit.Request(
                    photo: photo, sha256: SHA256Digest.hex(of: try Data(contentsOf: photo)),
                    instruction: "Remove the books.",
                    product: RecordedSubmission.Product(identifiers: [], name: "Made up", maker: nil, productURL: "")),
                estimate: client.estimate(), editor: client, spending: spending, catalog: catalog,
                into: folder.appending(path: "out"))
        }

        private func count(_ url: String, in transport: StandInTransport) -> Int {
            transport.requests.filter { $0.url.absoluteString == url }.count
        }

        @Test(arguments: [1, 5])
        func aStatusCheckThatFailsAndThenAnswersKeepsTheEdit(failures: Int) async throws {
            let failing = (0..<failures).map { Self.passing[$0 % Self.passing.count] }
            let transport = paidEdit(
                checks: failing + [Self.response("edit-running")] + failing + [Self.response("edit-success")],
                downloads: [.body(Self.png())])
            let spending = StandInSpending()
            let edited = try await run(client(transport), spending: spending)
            #expect(edited.cost.words == "$0.04" && edited.taskID == "made-up-edit-0001")
            #expect(spending.settled.map(\.words) == ["$0.04"] && spending.released == 0)
            #expect(count(Self.create, in: transport) == 1 && count(Self.files, in: transport) == 1)
            #expect(count(Self.task, in: transport) == 2 * failures + 2)
            #expect(count(Self.image, in: transport) == 1)
        }

        /// An answer that will not change ends the wait at its first check, though a later one would succeed.
        @Test(arguments: [
            (401, #"{"code": 1002, "message": "Made-up refusal"}"#, 1002), (404, "not found", 404),
            (200, #"{"code": 2001, "message": "Made-up refusal"}"#, 2001),
        ])
        func aRefusedStatusCheckEndsTheWaitAtOnce(status: Int, body: String, code: Int) async throws {
            let transport = StandInTransport(sequences: [
                Self.task: [.body(Data(body.utf8), status: status), Self.response("edit-success")],
                Self.image: [.body(Self.png())],
            ])
            let error = await failure { () throws(GenerationError) in
                _ = try await client(transport).waitForEdit(Self.submitted, into: folder)
            }
            guard case .checkFailed(code, _) = error else {
                Issue.record("expected a refused check, got \(String(describing: error))")
                return
            }
            #expect(transport.requests.count == 1)
        }

        /// Checks that fail until the time is up end as a timeout, the edit still counted and never sent again.
        @Test func checksThatOnlyFailEndAtTheTimeout() async throws {
            let transport = paidEdit(checks: [.failure(.unreachable("made-up reset"))], downloads: [])
            let spending = StandInSpending()
            await #expect(throws: ListingFailure.photoEdit(.timedOut, submitted: true)) {
                _ = try await run(client(transport, timeout: .milliseconds(100)), spending: spending)
            }
            #expect(spending.settled.isEmpty && spending.released == 0)
            #expect(count(Self.create, in: transport) == 1 && count(Self.image, in: transport) == 0)
        }

        /// Tells `began` once `url` has been asked for, and otherwise answers as `answers` does.
        private struct SignalingTransport: HTTPTransport {
            let answers: StandInTransport
            let url: String
            let began: @Sendable () -> Void

            func data(for request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
                defer { if request.url.absoluteString == url { began() } }
                return try await answers.data(for: request)
            }

            func download(
                _ url: URL, to file: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void
            ) async throws(TransportError) {
                defer { if url.absoluteString == self.url { began() } }
                try await answers.download(url, to: file, maximumBytes: maximumBytes, progress: progress)
            }
        }

        /// The pause before the next try is a minute here, so only the cancel can end the wait.
        @Test(.timeLimit(.minutes(1)), arguments: [true, false])
        func aCancelBetweenTriesIsCanceled(whileChecking: Bool) async throws {
            let lost = StandInTransport.Stub.failure(.unreachable("made-up reset"))
            let answers = StandInTransport([
                Self.task: whileChecking ? lost : Self.response("edit-success"), Self.image: lost,
            ])
            let (begun, began) = AsyncStream.makeStream(of: Void.self)
            let transport = SignalingTransport(
                answers: answers, url: whileChecking ? Self.task : Self.image, began: { began.finish() })
            let client = client(transport, pollInterval: .seconds(60), timeout: .seconds(600))
            let out = folder.appending(path: "out")
            let waiting = Task { () -> GenerationError? in
                defer { began.finish() }
                do throws(GenerationError) {
                    _ = try await client.waitForEdit(Self.submitted, into: out)
                    return nil
                } catch {
                    return error
                }
            }
            for await _ in begun {}
            waiting.cancel()
            #expect(await waiting.value == .canceled)
            #expect(answers.requests.count == (whileChecking ? 1 : 2))
        }

        @Test(arguments: 1..<TripoClient.downloadTries)
        func aDownloadThatFailsAndThenAnswersKeepsTheEdit(failures: Int) async throws {
            for failing in Self.passing {
                let transport = paidEdit(
                    checks: [Self.response("edit-success")],
                    downloads: Array(repeating: failing, count: failures) + [.body(Self.png())])
                let spending = StandInSpending()
                _ = try await run(client(transport), spending: spending)
                #expect(spending.settled.map(\.words) == ["$0.04"] && spending.released == 0)
                #expect(count(Self.create, in: transport) == 1 && count(Self.task, in: transport) == 1)
                let downloads = transport.requests.filter { $0.url.absoluteString == Self.image }
                #expect(downloads.count == failures + 1)
                #expect(downloads.allSatisfy { $0.headers["Authorization"] == nil })
            }
        }

        /// The last try's failure is the one told, without the signed address, and the edit stays counted.
        @Test func aDownloadIsTriedOnlySoManyTimes() async throws {
            let transport = paidEdit(
                checks: [Self.response("edit-success")],
                downloads: [.failure(.unreachable("made-up reset for \(Self.image)"))])
            let spending = StandInSpending()
            do {
                _ = try await run(client(transport), spending: spending)
                Issue.record("expected a failed download")
            } catch ListingFailure.photoEdit(.downloadFailed(let reason), submitted: true) {
                #expect(reason.contains("made-up reset for [address]") && !reason.contains("made-up-signature"))
            }
            #expect(count(Self.image, in: transport) == TripoClient.downloadTries)
            #expect(spending.settled.isEmpty && spending.released == 0)
        }

        @Test func aDownloadThatCannotSucceedIsTriedOnce() async throws {
            let answers: [StandInTransport.Stub] = [
                .declaring(length: TripoClient.maximumEditBytes + 1), .body(Data("made-up page".utf8)),
                .body(Data(), status: 403), .failure(.canceled),
            ]
            for answer in answers {
                let transport = StandInTransport(sequences: [
                    Self.task: [Self.response("edit-success")], Self.image: [answer, .body(Self.png())],
                ])
                _ = await failure { () throws(GenerationError) in
                    _ = try await client(transport).waitForEdit(Self.submitted, into: folder.appending(path: "out"))
                }
                #expect(count(Self.image, in: transport) == 1)
            }
        }
    }
#endif
