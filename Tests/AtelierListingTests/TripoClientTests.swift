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

    /// `TripoClient` over `StandInTransport` and `InMemorySecretStore`: made-up responses, no call to Tripo or the
    /// Keychain (decisions 443 and 447).
    @Suite(.serialized)
    struct TripoClientTests {
        private static let responses = repoRoot.appending(path: "Tests/AtelierListingTests/Resources/tripo")
        private static let files = TripoClient.baseURL.appending(path: "files").absoluteString
        private static let create = TripoClient.baseURL.appending(path: "generation/image-to-model").absoluteString
        private static let task = TripoClient.baseURL.appending(path: "tasks/made-up-task-0001").absoluteString
        private static let model = "https://downloads.example.com/made-up-task-0001/model.glb"

        private static let submitted = SubmittedGeneration(taskID: "made-up-task-0001", submittedAt: Date())

        private let folder: URL

        init() throws {
            folder = try temporaryDirectory()
        }

        private static func response(_ name: String) -> StandInTransport.Stub {
            .file(responses.appending(path: "\(name).json"))
        }

        private func photo() throws -> URL {
            let url = folder.appending(path: "photo.png")
            try SyntheticGLB.png(red: 240, green: 240, blue: 240).write(to: url)
            return url
        }

        private func client(
            _ transport: StandInTransport, secrets: InMemorySecretStore = .withMadeUpKey()
        ) -> TripoClient {
            TripoClient(transport: transport, secrets: secrets, pollInterval: .milliseconds(10), timeout: .seconds(5))
        }

        private func glb() throws -> URL {
            let url = folder.appending(path: "made-up.glb")
            try SyntheticGLB.write(SyntheticPieceModel.chair, frontAlongX: true, to: url)
            return url
        }

        @Test func submitUploadsThenCreates() async throws {
            let transport = StandInTransport([
                Self.files: Self.response("upload"), Self.create: Self.response("create"),
            ])
            let submitted = try await client(transport)
                .submit(photo: try photo(), options: GenerationOptions(textureQuality: .detailed, delight: true))
            #expect(submitted.taskID == "made-up-task-0001")
            let requests = transport.requests
            #expect(requests.map(\.url.absoluteString) == [Self.files, Self.create])
            #expect(requests.allSatisfy { $0.headers["Authorization"] == "Bearer made-up-key" })
            #expect(requests.allSatisfy { $0.method == "POST" })
            let upload = String(decoding: requests[0].body ?? Data(), as: UTF8.self)
            #expect(upload.contains("name=\"file\"; filename=\"photo.png\""))
            #expect(upload.contains("Content-Type: image/png"))
            let body = try JSONSerialization.jsonObject(with: requests[1].body ?? Data()) as? [String: Any] ?? [:]
            #expect(body.count == 6)
            #expect(body["input"] as? String == "file_made-up-0001")
            #expect(body["model"] as? String == "v3.1-20260211")
            #expect(body["texture"] as? Bool == true)
            #expect(body["pbr"] as? Bool == true)
            #expect(body["texture_quality"] as? String == "detailed")
            #expect(body["delight"] as? Bool == true)
        }

        @Test func waitPollsUntilSuccessAndDownloads() async throws {
            let transport = StandInTransport(sequences: [
                Self.task: [Self.response("queued"), Self.response("running"), Self.response("success")],
                Self.model: [.file(try glb())],
            ])
            let seen = Mutex<[Double]>([])
            let generated = try await client(transport).wait(
                for: SubmittedGeneration(taskID: "made-up-task-0001", submittedAt: Date()),
                into: folder.appending(path: "out")
            ) { progress in seen.withLock { $0.append(progress.fraction) } }
            #expect(seen.withLock { $0 } == [0, 0.4, 1])
            #expect(FileManager.default.fileExists(atPath: generated.file.path))
            #expect(ModelConverter.kind(of: generated.file) == .glb)
            #expect(generated.cost.words == "$0.30")
            #expect(generated.frontTurnDegrees == 270)
            // The signed download carries no key.
            let download = try #require(transport.requests.last)
            #expect(download.url.absoluteString == Self.model && download.headers["Authorization"] == nil)
        }

        @Test func failedTaskIsFree() async throws {
            let transport = StandInTransport([Self.task: Self.response("failed")])
            await #expect(throws: GenerationError.ended(status: "failed")) {
                _ = try await client(transport).wait(
                    for: SubmittedGeneration(taskID: "made-up-task-0001", submittedAt: Date()), into: folder
                ) { _ in }
            }
            #expect(!GenerationError.ended(status: "failed").wasCharged)
        }

        @Test func aLostCreateAnswerIsCountedAsCharged() async throws {
            let photo = try photo()
            for failure: TransportError in [.unreachable("made-up reset"), .timedOut, .canceled] {
                let transport = StandInTransport([Self.files: Self.response("upload"), Self.create: .failure(failure)])
                do throws(GenerationError) {
                    _ = try await client(transport).submit(photo: photo, options: GenerationOptions())
                    Issue.record("expected an unknown outcome for \(failure)")
                } catch {
                    guard case .outcomeUnknown = error else {
                        Issue.record("expected an unknown outcome for \(failure), got \(error)")
                        continue
                    }
                    #expect(error.wasCharged)
                }
            }
            let silent = StandInTransport([
                Self.files: Self.response("upload"), Self.create: .body(Data(#"{"code": 0, "data": {}}"#.utf8)),
            ])
            let noTask = "Tripo accepted the request but named no task: its answer has no `data.task_id`"
            await #expect(throws: GenerationError.outcomeUnknown(noTask)) {
                _ = try await client(silent).submit(photo: photo, options: GenerationOptions())
            }
        }

        /// A gateway's 5xx on the create call, without Tripo's own code, may hide an accepted task: held as charged.
        /// A 5xx carrying Tripo's non-zero code, and a 4xx, are refusals (the re-review's R1).
        @Test func aGatewayErrorOnCreateIsCountedAsCharged() async throws {
            let photo = try photo()
            let gateway = StandInTransport([
                Self.files: Self.response("upload"),
                Self.create: .body(Data("<html>Bad Gateway</html>".utf8), status: 502),
            ])
            await #expect(throws: GenerationError.outcomeUnknown("the service answered with status 502")) {
                _ = try await client(gateway).submit(photo: photo, options: GenerationOptions())
            }
            let tripo = StandInTransport([
                Self.files: Self.response("upload"),
                Self.create: .body(Data(#"{"code": 1000, "message": "Made-up server error"}"#.utf8), status: 500),
            ])
            await #expect(throws: GenerationError.rejected(code: 1000, message: "Made-up server error")) {
                _ = try await client(tripo).submit(photo: photo, options: GenerationOptions())
            }
            let client400 = StandInTransport([
                Self.files: Self.response("upload"), Self.create: .body(Data("bad request".utf8), status: 400),
            ])
            await #expect(throws: GenerationError.rejected(code: 400, message: "status 400")) {
                _ = try await client(client400).submit(photo: photo, options: GenerationOptions())
            }
        }

        /// A create call answered 2xx without Tripo's code is no refusal: it names its task, or may hide one (decision
        /// 1615).
        @Test(arguments: [201, 202])
        func aCreateAcceptedWithoutACodeIsNotARefusal(status: Int) async throws {
            let photo = try photo()
            let empty = StandInTransport([
                Self.files: Self.response("upload"), Self.create: .body(Data(), status: status),
            ])
            do throws(GenerationError) {
                _ = try await client(empty).submit(photo: photo, options: GenerationOptions())
                Issue.record("expected an unknown outcome")
            } catch {
                guard case .outcomeUnknown = error else {
                    Issue.record("expected an unknown outcome, got \(error)")
                    return
                }
            }
            let named = StandInTransport([
                Self.files: Self.response("upload"),
                Self.create: .body(Data(#"{"data": {"task_id": "made-up-task-0202"}}"#.utf8), status: status),
            ])
            let task = try await client(named).submit(photo: photo, options: GenerationOptions())
            #expect(task.taskID == "made-up-task-0202")
        }

        @Test func aFailedUploadOrARefusedCreateIsNotCharged() async throws {
            let photo = try photo()
            let upload = StandInTransport([Self.files: .failure(.unreachable("made-up reset"))])
            do throws(GenerationError) {
                _ = try await client(upload).submit(photo: photo, options: GenerationOptions())
                Issue.record("expected a refusal")
            } catch {
                #expect(!error.wasCharged)
            }
            let refused = StandInTransport([
                Self.files: Self.response("upload"),
                Self.create: .body(Data(#"{"code": 2010, "message": "Made-up refusal"}"#.utf8), status: 403),
            ])
            do throws(GenerationError) {
                _ = try await client(refused).submit(photo: photo, options: GenerationOptions())
                Issue.record("expected a refusal")
            } catch {
                #expect(!error.wasCharged)
            }
        }

        /// An upload that ran out of time came before any task, so it is a refusal that charged nothing, and not the
        /// twenty minutes a task may take (decision 1901).
        @Test func anUploadThatTimesOutIsARefusal() async throws {
            let transport = StandInTransport([Self.files: .failure(.timedOut)])
            let photo = try photo()
            do throws(GenerationError) {
                _ = try await client(transport).submit(photo: photo, options: GenerationOptions())
                Issue.record("expected a refusal")
            } catch {
                #expect(error == .rejected(code: -1, message: "The photo took too long to send."))
                #expect(!error.description.contains("twenty minutes"))
            }
            #expect(transport.requests.count == 1)
        }

        @Test func rejectedRequestIsNotCharged() async throws {
            let transport = StandInTransport([Self.files: .file(Self.responses.appending(path: "rejected.json"))])
            await #expect(
                throws: GenerationError.rejected(code: 2010, message: "Made-up refusal: the balance is too low.")
            ) {
                _ = try await client(transport).submit(photo: try photo(), options: GenerationOptions())
            }
            #expect(transport.requests.count == 1)
        }

        @Test func expiredFilesAreExpired() async throws {
            let transport = StandInTransport([Self.task: Self.response("expired")])
            await #expect(throws: GenerationError.expired) {
                _ = try await client(transport).wait(
                    for: SubmittedGeneration(taskID: "made-up-task-0001", submittedAt: Date()), into: folder
                ) { _ in }
            }
        }

        @Test func keyNeverAppearsInErrors() async throws {
            let echo = Data(#"{"code": 1002, "message": "Invalid key made-up-key"}"#.utf8)
            let transport = StandInTransport([
                Self.files: .failure(.unreachable("made-up-key leaked")), Self.task: .body(echo, status: 401),
            ])
            var descriptions: [String] = []
            let picture = try photo()
            do throws(GenerationError) {
                _ = try await client(transport).submit(photo: picture, options: GenerationOptions())
            } catch {
                descriptions.append(error.description)
            }
            do throws(GenerationError) {
                _ = try await client(transport).wait(
                    for: SubmittedGeneration(taskID: "made-up-task-0001", submittedAt: Date()), into: folder
                ) { _ in }
            } catch {
                descriptions.append(error.description)
            }
            #expect(descriptions.count == 2)
            #expect(descriptions.allSatisfy { !$0.contains("made-up-key") }, "\(descriptions)")
            let noKey = TripoClient(transport: transport, secrets: InMemorySecretStore())
            await #expect(throws: GenerationError.noKey(.missing(.tripo))) {
                _ = try await noKey.submit(photo: try photo(), options: GenerationOptions())
            }
        }

        @Test func rateLimitWaitsOnce() async throws {
            let reset = String(Int(Date().timeIntervalSince1970))
            let limited = StandInTransport.Stub.body(
                Data(#"{"code": 1007, "message": "made-up limit"}"#.utf8), status: 429,
                headers: ["X-RateLimit-Reset": reset])
            let transport = StandInTransport(sequences: [
                Self.files: [limited, Self.response("upload")], Self.create: [Self.response("create")],
            ])
            _ = try await client(transport).submit(photo: try photo(), options: GenerationOptions())
            #expect(transport.requests.map(\.url.absoluteString) == [Self.files, Self.files, Self.create])
            let twice = StandInTransport(sequences: [Self.files: [limited]])
            await #expect(throws: GenerationError.rejected(code: 1007, message: "made-up limit")) {
                _ = try await client(twice).submit(photo: try photo(), options: GenerationOptions())
            }
            #expect(twice.requests.count == 2)
        }

        /// A 429 is waited out as `Retry-After` says, which a full category sends, else until the rate limit's reset,
        /// else for 5 s, and never longer than a minute (decision 1341).
        @Test func theWaitAfterA429IsWhatTripoAsks() {
            let now = Date(timeIntervalSince1970: 1000)
            func seconds(_ headers: [String: String]) -> Double { TripoClient.retryDelay(headers, now: now) }
            #expect(seconds(["retry-after": "20", "X-RateLimit-Reset": "1002"]) == 20)
            #expect(seconds(["X-RateLimit-Reset": "1012"]) == 12)
            #expect(seconds(["Retry-After": "Tue, 22 Dec 2026 10:00:00 GMT", "X-RateLimit-Reset": "1012"]) == 12)
            #expect(seconds([:]) == 5)
            #expect(seconds(["Retry-After": "600"]) == 60 && seconds(["Retry-After": "0"]) == 1)
            #expect(seconds(["Retry-After": "nan"]) == 5)
        }

        /// Code 2000 on the create request is the account's limit, whatever the status: nothing was charged. After a 429
        /// the request is sent once more, which is harmless, since a refused one started nothing (decision 1341).
        @Test(arguments: [200, 400, 429])
        func aBusyAccountIsBusyAndNotCharged(status: Int) async throws {
            let reset = String(Int(Date().timeIntervalSince1970))
            let busy = StandInTransport.Stub.body(
                Data(#"{"code": 2000, "message": "You have exceeded the limit of generation"}"#.utf8), status: status,
                headers: ["X-RateLimit-Reset": reset])
            let transport = StandInTransport([Self.files: Self.response("upload"), Self.create: busy])
            await #expect(throws: GenerationError.busy) {
                _ = try await client(transport).submit(photo: try photo(), options: GenerationOptions())
            }
            #expect(transport.requests.filter { $0.url.absoluteString == Self.create }.count == (status == 429 ? 2 : 1))
            #expect(!GenerationError.busy.wasCharged)
            #expect(GenerationError.busy.description.contains("nothing was charged"))
            // Once a task runs, the same code says nothing about its charge. A 429 is asked again (decision 1421).
            guard status != 429 else { return }
            let polling = StandInTransport([Self.task: busy])
            await #expect(
                throws: GenerationError.checkFailed(code: 2000, message: "You have exceeded the limit of generation")
            ) {
                _ = try await client(polling).wait(
                    for: SubmittedGeneration(taskID: "made-up-task-0001", submittedAt: Date()), into: folder
                ) { _ in }
            }
        }

        /// A generation's checks go on past a lost one, and past a rate limit that outlasts the one wait `send` makes
        /// (decision 1421).
        @Test func aGenerationOutlastsFailedChecks() async throws {
            let limited = StandInTransport.Stub.body(
                Data(#"{"code": 1007, "message": "made-up limit"}"#.utf8), status: 429, headers: ["Retry-After": "0"])
            let transport = StandInTransport(sequences: [
                Self.task: [.failure(.timedOut), limited, limited, Self.response("success")],
                Self.model: [.file(try glb())],
            ])
            let made = try await client(transport).wait(
                for: SubmittedGeneration(taskID: "made-up-task-0001", submittedAt: Date()), into: folder
            ) { _ in }
            #expect(made.taskID == "made-up-task-0001")
            #expect(transport.requests.filter { $0.url.absoluteString == Self.task }.count == 4)
        }

        /// A model's download is tried again after a failure that may pass, the paid task never asked for again and the
        /// key never sent with the signed address (decision 1490).
        @Test(arguments: 1..<TripoClient.downloadTries)
        func aModelsDownloadThatFailsAndThenAnswersKeepsTheModel(failures: Int) async throws {
            let failing: [StandInTransport.Stub] = [
                .failure(.unreachable("made-up reset")), .failure(.timedOut),
                .body(Data("made-up gateway page".utf8), status: 503),
            ]
            for failure in failing {
                let transport = StandInTransport(sequences: [
                    Self.task: [Self.response("success")],
                    Self.model: Array(repeating: failure, count: failures) + [.file(try glb())],
                ])
                let made = try await client(transport).wait(for: Self.submitted, into: folder.appending(path: "out")) {
                    _ in
                }
                #expect(ModelConverter.kind(of: made.file) == .glb)
                let downloads = transport.requests.filter { $0.url.absoluteString == Self.model }
                #expect(downloads.count == failures + 1)
                #expect(downloads.allSatisfy { $0.headers["Authorization"] == nil })
                #expect(transport.requests.count == failures + 2)
            }
        }

        /// The tries end: a download that only fails, and at once one that cannot succeed, is `downloadFailed`, which
        /// keeps the generation pending (decision 1490).
        @Test func aModelsDownloadIsTriedOnlySoManyTimes() async throws {
            for (failure, tries) in [
                (StandInTransport.Stub.failure(.unreachable("made-up reset")), TripoClient.downloadTries),
                (.body(Data("gone".utf8), status: 404), 1),
            ] {
                let transport = StandInTransport([Self.task: Self.response("success"), Self.model: failure])
                do throws(GenerationError) {
                    _ = try await client(transport).wait(for: Self.submitted, into: folder) { _ in }
                    Issue.record("expected a failed download")
                } catch {
                    guard case .downloadFailed = error else {
                        Issue.record("expected a failed download, got \(error)")
                        continue
                    }
                    #expect(error.wasCharged)
                }
                #expect(transport.requests.filter { $0.url.absoluteString == Self.model }.count == tries)
            }
        }

        /// A check Tripo refuses, or whose answer cannot be read, is not a refusal of the generation, which began and
        /// is charged (decision 1491).
        @Test(arguments: [
            (401, #"{"code": 1002, "message": "Made-up refusal"}"#, "Made-up refusal"),
            (200, #"{"code": 0}"#, "`data`"),
        ])
        func aRefusedCheckNeverSaysTheGenerationDidNotBegin(status: Int, body: String, says: String) async throws {
            let transport = StandInTransport([Self.task: .body(Data(body.utf8), status: status)])
            do throws(GenerationError) {
                _ = try await client(transport).wait(for: Self.submitted, into: folder) { _ in }
                Issue.record("expected a failed check")
            } catch {
                guard case .checkFailed = error else {
                    Issue.record("expected a failed check, got \(error)")
                    return
                }
                #expect(error.wasCharged)
                let words = error.description
                #expect(!words.contains("refused before it began"), "\(words)")
                #expect(words.contains("counted as charged") && words.contains("pending"), "\(words)")
                #expect(words.contains(says) && !words.contains("(-1)"), "\(words)")
            }
        }

        @Test func cancelStopsPolling() async throws {
            let transport = StandInTransport([Self.task: Self.response("running")])
            let client = client(transport)
            let folder = folder
            let waiting = Task {
                try await client.wait(
                    for: SubmittedGeneration(taskID: "made-up-task-0001", submittedAt: Date()), into: folder
                ) { _ in }
            }
            try await Task.sleep(for: .milliseconds(100))
            waiting.cancel()
            await #expect(throws: GenerationError.canceled) { _ = try await waiting.value }
            let count = transport.requests.count
            try await Task.sleep(for: .milliseconds(100))
            #expect(transport.requests.count == count)
        }

        @Test func refusesAnUnsuitablePhoto() async throws {
            let text = folder.appending(path: "photo.jpg")
            try Data("made-up text".utf8).write(to: text)
            let transport = StandInTransport()
            await #expect(
                throws: GenerationError.unsuitablePhoto("it is not an image that can be read as a JPEG or PNG")
            ) {
                _ = try await client(transport).submit(photo: text, options: GenerationOptions())
            }
            #expect(transport.requests.isEmpty)
        }

        /// A photo in another format, here a made-up TIFF standing in for the WebP and AVIF image servers send, is
        /// converted to a JPEG before upload (decision 458).
        @Test func convertsAnotherImageFormatToJPEG() async throws {
            let png = SyntheticGLB.png(red: 240, green: 240, blue: 240)
            let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let tiff = NSMutableData()
            let destination = try #require(
                CGImageDestinationCreateWithData(tiff as CFMutableData, UTType.tiff.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            #expect(CGImageDestinationFinalize(destination))
            let url = folder.appending(path: "photo.jpg")
            try (tiff as Data).write(to: url)
            let transport = StandInTransport([
                Self.files: Self.response("upload"), Self.create: Self.response("create"),
            ])
            _ = try await client(transport).submit(photo: url, options: GenerationOptions())
            let upload = String(decoding: transport.requests[0].body ?? Data(), as: UTF8.self)
            #expect(upload.contains("Content-Type: image/jpeg"))
            #expect(upload.contains("filename=\"photo.jpg\""))
        }

        /// A 60 by 40 image, its left half red and its right half blue as stored, with an EXIF orientation, if any.
        private func drawn(_ type: UTType, orientation: Int?, name: String) throws -> URL {
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(
                CGContext(
                    data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 30, height: 40))
            context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            context.fill(CGRect(x: 30, y: 0, width: 30, height: 40))
            let url = folder.appending(path: name)
            let destination = try #require(
                CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(
                destination, try #require(context.makeImage()),
                orientation.map { [kCGImagePropertyOrientation: $0] as CFDictionary })
            try #require(CGImageDestinationFinalize(destination))
            return url
        }

        private func orientation(_ data: Data) throws -> Int {
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            return (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        }

        /// Whether the stored pixel at a fraction of the width and height, from the top left, is more red than blue.
        private func isRed(_ data: Data, x: Double, y: Double) throws -> Bool {
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            try pixels.withUnsafeMutableBytes { buffer in
                let context = try #require(
                    CGContext(
                        data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                        bytesPerRow: image.width * 4, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            let index = (Int(y * Double(image.height)) * image.width + Int(x * Double(image.width))) * 4
            return pixels[index] > pixels[index + 2]
        }

        /// A turned photo is sent as it is shown, with no turn left to apply, whatever its format: a made-up TIFF
        /// standing in for an iPhone's HEIC, a JPEG and a PNG, at a half turn and both quarter turns (decision 1338).
        @Test(
            arguments: [UTType.tiff, .jpeg, .png],
            [(3, 60, 40, 0.75, 0.5), (6, 40, 60, 0.5, 0.25), (8, 40, 60, 0.5, 0.75)])
        func aTurnedPhotoIsSentUpright(type: UTType, turned: (Int, Int, Int, Double, Double)) throws {
            let (turn, width, height, redX, redY) = turned
            let file = try drawn(type, orientation: turn, name: "turned")
            try #require(try orientation(Data(contentsOf: file)) == turn)
            let photo = try TripoClient.photo(at: file)
            #expect(photo.mime == "image/jpeg")
            #expect(photo.ext == "jpg")
            #expect(try orientation(photo.data) == 1)
            let source = try #require(CGImageSourceCreateWithData(photo.data as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == width && image.height == height)
            #expect(try isRed(photo.data, x: redX, y: redY))
            #expect(try !isRed(photo.data, x: 1 - redX, y: 1 - redY))
        }

        /// A TIFF with no turn is converted as it is stored.
        @Test func anUnturnedTIFFIsConverted() throws {
            let photo = try TripoClient.photo(at: try drawn(.tiff, orientation: 1, name: "photo.tiff"))
            #expect(photo.mime == "image/jpeg")
            #expect(try isRed(photo.data, x: 0.25, y: 0.5))
            #expect(try !isRed(photo.data, x: 0.75, y: 0.5))
        }

        /// A JPEG or PNG with no turn, tagged 1 or not tagged at all, is sent byte for byte.
        @Test(arguments: [UTType.jpeg, .png], [1, nil])
        func anUnturnedJPEGOrPNGIsSentAsItIs(type: UTType, turn: Int?) throws {
            let file = try drawn(type, orientation: turn, name: "photo")
            let photo = try TripoClient.photo(at: file)
            #expect(photo.data == (try Data(contentsOf: file)))
            #expect(photo.mime == (type == .jpeg ? "image/jpeg" : "image/png"))
        }
    }
#endif
