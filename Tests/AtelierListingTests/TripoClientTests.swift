#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierListing

    /// `TripoClient` over `StandInTransport` and `StandInSecrets`: made-up responses, no call to Tripo (decision 443).
    @Suite(.serialized)
    struct TripoClientTests {
        private static let responses = repoRoot.appending(path: "Tests/AtelierListingTests/Resources/tripo")
        private static let files = TripoClient.baseURL.appending(path: "files").absoluteString
        private static let create = TripoClient.baseURL.appending(path: "generation/image-to-model").absoluteString
        private static let task = TripoClient.baseURL.appending(path: "tasks/made-up-task-0001").absoluteString
        private static let model = "https://downloads.example.com/made-up-task-0001/model.glb"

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

        private func client(_ transport: StandInTransport, secrets: StandInSecrets = StandInSecrets()) -> TripoClient {
            TripoClient(
                transport: transport, secrets: secrets, keyReference: "op://Made-Up/Tripo/credential",
                pollInterval: .milliseconds(10), timeout: .seconds(5))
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
                Self.files: .body(echo, status: 401), Self.task: .failure(.unreachable("made-up-key leaked")),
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
            let noKey = TripoClient(transport: transport, secrets: StandInSecrets(), keyReference: nil)
            await #expect(throws: GenerationError.noKey(.noReference)) {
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
            await #expect(throws: GenerationError.unsuitablePhoto("it is not a JPEG or PNG")) {
                _ = try await client(transport).submit(photo: text, options: GenerationOptions())
            }
            #expect(transport.requests.isEmpty)
        }
    }
#endif
