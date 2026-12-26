#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierListing

    /// A page's own models fetched through `StandInTransport` and prepared (decision 440): made-up models only.
    @Suite(.serialized)
    struct ListingModelPreparerTests {
        private let folder: URL

        init() throws {
            folder = FileManager.default.temporaryDirectory.appending(
                path: "ListingModelPreparerTests-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        /// A made-up box GLB with `subdivisions` quads a side: 12 × subdivisions² triangles.
        private func box(_ subdivisions: Int, _ name: String, extensions: [String] = []) throws -> URL {
            let url = folder.appending(path: name)
            try SyntheticGLB.write(
                [SyntheticPieceModel.chair[0]], subdivisions: subdivisions, extensionsRequired: extensions, to: url)
            return url
        }

        private func prepare(_ links: [PageModelLink], _ transport: StandInTransport)
            async throws(ModelPreparationError)
            -> PreparedPageModel
        {
            try await ListingModelPreparer(transport: transport)
                .prepare(links, workFolder: folder.appending(path: "work-\(UUID().uuidString)")) { _ in }
        }

        @Test func prefersUSDZThenGLB() {
            let links = [
                PageModelLink(url: "https://a.example.com/v.glb", format: .glb, source: .modelViewer),
                PageModelLink(url: "https://a.example.com/j.glb", format: .glb, source: .jsonLD3DModel),
                PageModelLink(url: "https://a.example.com/v.usdz", format: .usdz, source: .modelViewer),
                PageModelLink(url: "https://a.example.com/a.usdz", format: .usdz, source: .arLink),
                PageModelLink(url: "https://a.example.com/a.usdz", format: .usdz, source: .modelViewer),
            ]
            #expect(
                PageModelLink.preferred(links).map(\.url) == [
                    "https://a.example.com/a.usdz", "https://a.example.com/v.usdz", "https://a.example.com/j.glb",
                    "https://a.example.com/v.glb",
                ])
        }

        @Test func ikeaPatternPicksLevels() async throws {
            // 12 × 16² = 3,072; 12 × 61² = 44,652; 12 × 158² = 299,568.
            let transport = StandInTransport([
                "https://models.example.com/made-up-chair/lod1.glb": .file(try box(16, "lod1.glb")),
                "https://models.example.com/made-up-chair/lod2.glb": .file(try box(61, "lod2.glb")),
                "https://models.example.com/made-up-chair/lod3.glb": .file(try box(158, "lod3.glb")),
            ])
            let links = (1...3).map {
                PageModelLink(
                    url: "https://models.example.com/made-up-chair/lod\($0).glb", format: .glb, source: .jsonLD3DModel)
            }
            let prepared = try await prepare(links, transport)
            #expect(prepared.workingTriangles == 44_652)
            #expect(prepared.fullTriangles == 299_568)
            #expect(prepared.source == links[0])
            #expect(prepared.notes.isEmpty)
        }

        @Test func oneBadCandidateFallsThrough() async throws {
            let notZip = folder.appending(path: "sofa.usdz")
            try Data("made-up text, not a model".utf8).write(to: notZip)
            let transport = StandInTransport([
                "https://models.example.com/made-up-daybed/sofa.usdz": .file(notZip),
                "https://models.example.com/made-up-daybed/sofa.glb": .file(try box(1, "sofa.glb")),
            ])
            let prepared = try await prepare(
                [
                    PageModelLink(
                        url: "https://models.example.com/made-up-daybed/sofa.glb", format: .glb, source: .modelViewer),
                    PageModelLink(
                        url: "https://models.example.com/made-up-daybed/sofa.usdz", format: .usdz, source: .arLink),
                ], transport)
            #expect(prepared.source.format == .glb)
            #expect(prepared.workingTriangles == 12)
            #expect(prepared.notes.count == 1)
            #expect(prepared.notes.first?.contains("sofa.usdz") == true)
            // The USDZ was tried first.
            #expect(transport.requests.first?.url.lastPathComponent == "sofa.usdz")
        }

        @Test func hugeDownloadIsRefused() async throws {
            let transport = StandInTransport(["https://models.example.com/huge.usdz": .declaring(length: 2 << 30)])
            await #expect(throws: TransportError.tooLarge(limit: ListingModelPreparer.maximumBytes)) {
                try await transport.download(
                    URL(string: "https://models.example.com/huge.usdz")!, to: folder.appending(path: "huge.usdz"),
                    maximumBytes: ListingModelPreparer.maximumBytes
                ) { _ in }
            }
            #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "huge.usdz").path))
            do throws(ModelPreparationError) {
                _ = try await prepare(
                    [PageModelLink(url: "https://models.example.com/huge.usdz", format: .usdz, source: .arLink)],
                    transport)
                Issue.record("a 2 GiB model was accepted")
            } catch {
                guard case .noUsableModel(let sentences) = error else { throw error }
                #expect(sentences.count == 1 && sentences[0].contains("huge.usdz"))
            }
        }

        /// A download that failed for now is told apart from a model that is gone (decision 1867).
        @Test(arguments: [(TransportError.timedOut, true), (.status(503), true), (.status(404), false)])
        func aDownloadThatMayPassIsSaid(failure: TransportError, mayPass: Bool) async throws {
            let transport = StandInTransport(["https://models.example.com/sofa.usdz": .failure(failure)])
            do throws(ModelPreparationError) {
                _ = try await prepare(
                    [PageModelLink(url: "https://models.example.com/sofa.usdz", format: .usdz, source: .arLink)],
                    transport)
                Issue.record("a model that never arrived was accepted")
            } catch {
                switch error {
                case .notDownloaded(let sentences): #expect(mayPass && sentences.count == 1)
                case .noUsableModel(let sentences): #expect(!mayPass && sentences.count == 1)
                case .canceled: throw error
                }
            }
        }

        /// The made-up Draco stool, a copy of `AtelierUSDTests`' fixture: 24 triangles, 0.8 m wide (decision 516).
        private func stool() throws -> URL {
            try #require(
                Bundle.module.url(forResource: "made-up-stool-draco", withExtension: "glb", subdirectory: "Resources"))
        }

        @Test func dracoOnlyModelIsDecodedAndPrepared() async throws {
            let link = PageModelLink(
                url: "https://models.example.com/made-up-stool/simple+draco.glb", format: .glb, source: .jsonLD3DModel)
            let transport = StandInTransport([link.url: .file(try stool())])
            let prepared = try await prepare([link], transport)
            #expect(prepared.source == link)
            #expect(prepared.workingTriangles == 24)
            #expect(prepared.full == nil)
            #expect(prepared.notes.isEmpty)
            let bounds = try PieceModelCheck.measurement(modelAt: prepared.working).bounds
            #expect(abs(bounds.width - 0.8) < 0.002 && abs(bounds.height - 0.9) < 0.002)
        }

        @Test func dracoModelThatCannotBeDecodedSaysWhy() async throws {
            // Declares Draco and holds none.
            let broken = try box(1, "draco.glb", extensions: ["KHR_draco_mesh_compression"])
            let transport = StandInTransport(["https://models.example.com/draco.glb": .file(broken)])
            do throws(ModelPreparationError) {
                _ = try await prepare(
                    [PageModelLink(url: "https://models.example.com/draco.glb", format: .glb, source: .jsonLD3DModel)],
                    transport)
                Issue.record("a Draco model with no Draco data was accepted")
            } catch {
                guard case .noUsableModel(let sentences) = error else { throw error }
                #expect(
                    sentences == [
                        "The GLB from the page's product record (draco.glb) uses Draco compression and could not be "
                            + "decoded: The GLB is malformed: no primitive holds Draco data."
                    ])
            }
        }

        @Test func dracoFileIsDecodedWhenPreparedAlone() async throws {
            let prepared = try await ListingModelPreparer(transport: StandInTransport())
                .prepare(file: try stool(), workFolder: folder.appending(path: "alone"))
            #expect(prepared.workingTriangles == 24)
        }

        @Test func allBadGivesSentences() async throws {
            let transport = StandInTransport([
                "https://models.example.com/missing.usdz": .body(Data(), status: 404)
            ])
            do throws(ModelPreparationError) {
                _ = try await prepare(
                    [
                        PageModelLink(url: "https://models.example.com/missing.usdz", format: .usdz, source: .arLink),
                        PageModelLink(
                            url: "https://models.example.com/unstubbed.glb", format: .glb, source: .modelViewer),
                    ], transport)
                Issue.record("nothing usable was accepted")
            } catch {
                guard case .notDownloaded(let sentences) = error else { throw error }
                #expect(sentences.count == 2)
                #expect(sentences[0].contains("missing.usdz") && sentences[0].contains("404"))
                #expect(sentences[1].contains("unstubbed.glb"))
            }
        }

        @Test func noLinksSaysSo() async throws {
            do throws(ModelPreparationError) {
                _ = try await prepare([], StandInTransport())
                Issue.record("no links gave a model")
            } catch {
                #expect(error == .noUsableModel([]))
                #expect(error.description == "The page has no 3D model.")
            }
        }
    }
#endif
