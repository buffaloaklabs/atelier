#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierListing

    /// `TripoClient`'s texture task over `StandInTransport` and `InMemorySecretStore`: made-up answers, no call to Tripo
    /// or the Keychain (decision 568).
    @Suite(.serialized)
    struct TripoRetextureTests {
        private static let responses = repoRoot.appending(path: "Tests/AtelierListingTests/Resources/tripo")
        private static let files = TripoClient.baseURL.appending(path: "files").absoluteString
        private static let create = TripoClient.baseURL.appending(path: "models/texture").absoluteString
        private static let task = TripoClient.baseURL.appending(path: "tasks/made-up-texture-0001").absoluteString
        private static let model = "https://downloads.example.com/made-up-texture-0001/model.glb"

        private let folder: URL

        init() throws {
            folder = try temporaryDirectory()
        }

        private static func response(_ name: String) -> StandInTransport.Stub {
            .file(responses.appending(path: "\(name).json"))
        }

        private func client(_ transport: StandInTransport) -> TripoClient {
            TripoClient(
                transport: transport, secrets: InMemorySecretStore.withMadeUpKey(), pollInterval: .milliseconds(10),
                timeout: .seconds(5))
        }

        private func original() throws -> URL {
            let url = folder.appending(path: "original.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: url)
            return url
        }

        private func swatch() throws -> URL {
            let url = folder.appending(path: "swatch.png")
            try SyntheticGLB.png(red: 200, green: 190, blue: 170).write(to: url)
            return url
        }

        private func bodies(_ transport: StandInTransport) throws -> (uploads: [String], create: [String: Any]) {
            let requests = transport.requests
            let uploads = requests.filter { $0.url.absoluteString == Self.files }
                .map { String(decoding: $0.body ?? Data(), as: UTF8.self) }
            let create = try #require(requests.last { $0.url.absoluteString == Self.create })
            let body = try JSONSerialization.jsonObject(with: create.body ?? Data()) as? [String: Any] ?? [:]
            return (uploads, body)
        }

        /// A model too large as OBJ is refused with its size, before anything is sent (decision 605).
        @Test func aModelTooLargeIsRefusedBeforeSending() throws {
            let model = try original()
            #expect(throws: GenerationError.self) { _ = try TripoClient.uploadableModel(from: model, limit: 16) }
            do {
                _ = try TripoClient.uploadableModel(from: model, limit: 16)
            } catch {
                #expect(error.description.contains("Nothing was charged"))
            }
            #expect(try TripoClient.uploadableModel(from: model).count > 16)
        }

        /// A swatch goes as a style beside the words; the model as an OBJ stood up on the floor.
        @Test func aSwatchIsSentAsAStyleBesideTheWords() async throws {
            let transport = StandInTransport(sequences: [
                Self.files: [Self.response("upload"), Self.response("upload")],
                Self.create: [Self.response("texture-create")],
            ])
            let prompt = RetexturePrompt(
                text: "A chair upholstered in Made-Up Oatmeal fabric, with walnut legs.", image: try swatch(),
                imageRole: .style)
            let submitted = try await client(transport).submit(
                RetextureRequest(model: try original(), prompt: prompt))
            #expect(submitted.taskID == "made-up-texture-0001")
            let (uploads, body) = try bodies(transport)
            #expect(uploads.count == 2)
            #expect(uploads[0].contains("filename=\"model.obj\"") && uploads[0].contains("\nv "))
            #expect(uploads[1].contains("filename=\"fabric.png\""))
            #expect(body["input"] as? String == "file_made-up-0001")
            #expect(body["texture_quality"] as? String == "standard")
            #expect(body["pbr"] as? Bool == true)
            let texture = body["texture_prompt"] as? [String: Any] ?? [:]
            #expect(texture["text"] as? String == prompt.text)
            #expect(texture["style_image"] as? String == "file_made-up-0001")
            #expect(texture["image"] == nil)
            #expect(transport.requests.allSatisfy { $0.headers["Authorization"] == "Bearer made-up-key" })
        }

        /// A photo of the product goes as the image alone; with no image, the words alone.
        @Test func aPhotoIsSentAsTheImageAndNoImageAsWords() async throws {
            let photo = StandInTransport(sequences: [
                Self.files: [Self.response("upload"), Self.response("upload")],
                Self.create: [Self.response("texture-create")],
            ])
            _ = try await client(photo).submit(
                RetextureRequest(
                    model: try original(),
                    prompt: RetexturePrompt(text: "A chair.", image: try swatch(), imageRole: .view),
                    quality: .detailed))
            let viewed = try bodies(photo).create
            #expect(viewed["texture_prompt"] as? [String: String] == ["image": "file_made-up-0001"])
            #expect(viewed["texture_quality"] as? String == "detailed")

            let words = StandInTransport([
                Self.files: Self.response("upload"), Self.create: Self.response("texture-create"),
            ])
            _ = try await client(words).submit(
                RetextureRequest(model: try original(), prompt: RetexturePrompt(text: "A chair.")))
            #expect(try bodies(words).create["texture_prompt"] as? [String: String] == ["text": "A chair."])
        }

        /// A retexture refused because the account is busy started nothing (decision 1341).
        @Test func aBusyAccountRefusesARetextureForNothing() async throws {
            let transport = StandInTransport([
                Self.files: Self.response("upload"),
                Self.create: .body(
                    Data(#"{"code": 2000, "message": "You have exceeded the limit of generation"}"#.utf8), status: 400),
            ])
            let request = RetextureRequest(model: try original(), prompt: RetexturePrompt(text: "A chair."))
            await #expect(throws: GenerationError.busy) { _ = try await client(transport).submit(request) }
        }

        /// The task is polled and its model downloaded in the frame it was sent, at Tripo's own cost.
        @Test func theRetexturedModelIsDownloaded() async throws {
            let glb = folder.appending(path: "made-up.glb")
            try SyntheticGLB.write(SyntheticPieceModel.chair, frontAlongX: false, to: glb)
            let transport = StandInTransport(sequences: [
                Self.task: [Self.response("texture-running"), Self.response("texture-success")],
                Self.model: [.file(glb)],
            ])
            let model = try await client(transport).waitForRetexture(
                SubmittedGeneration(taskID: "made-up-texture-0001", submittedAt: Date()),
                into: folder.appending(path: "out")
            ) { _ in }
            #expect(FileManager.default.fileExists(atPath: model.file.path))
            #expect(model.cost.words == "$0.10" && model.frontTurnDegrees == 0)
            #expect(client(transport).estimate(.detailed).words == "$0.20")
        }

        /// A lost answer to the create request is counted as charged (decision 453).
        @Test func aLostAnswerIsUnknown() async throws {
            let transport = StandInTransport([Self.files: Self.response("upload"), Self.create: .failure(.timedOut)])
            await #expect(throws: GenerationError.self) {
                _ = try await client(transport).submit(
                    RetextureRequest(model: try original(), prompt: RetexturePrompt(text: "A chair.")))
            }
            let model = try original()
            do throws(GenerationError) {
                _ = try await client(transport).submit(
                    RetextureRequest(model: model, prompt: RetexturePrompt(text: "A chair.")))
            } catch {
                #expect(error.wasCharged)
            }
        }
    }
#endif
