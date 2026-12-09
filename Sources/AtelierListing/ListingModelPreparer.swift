#if os(macOS)
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// Fetches a page's own models and prepares the best (decisions 437, 438 and 440): links in P11's order, at most
    /// `maximumCandidates` downloaded, each at most `maximumBytes`. Each USDZ is tried alone; the GLBs that convert are
    /// prepared together as levels of detail, as IKEA's are. A GLB that needs Draco compression is refused (decision
    /// 440). A candidate's failure is a sentence and the next is tried.
    public struct ListingModelPreparer: ModelPreparing {
        public static let maximumCandidates = 8
        public static let maximumBytes: Int64 = 200 * 1024 * 1024

        private let transport: any HTTPTransport

        public init(transport: any HTTPTransport) {
            self.transport = transport
        }

        public func prepare(
            _ links: [PageModelLink], workFolder: URL, progress: @escaping @Sendable (String) -> Void
        ) async throws(ModelPreparationError) -> PreparedPageModel {
            let ordered = Array(PageModelLink.preferred(links).prefix(Self.maximumCandidates))
            var notes: [String] = []
            var glbs: [(link: PageModelLink, file: URL)] = []
            do {
                try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
            } catch {
                throw .noUsableModel(["The work folder could not be made: \(error.localizedDescription)"])
            }
            for (index, link) in ordered.enumerated() {
                if Task.isCancelled { throw .canceled }
                let name = Self.name(of: link)
                guard let url = URL(string: link.url), url.scheme == "https" || url.scheme == "http" else {
                    notes.append("\(Self.what(link)) (\(name)) has no web address that can be downloaded.")
                    continue
                }
                let file = workFolder.appending(path: "download-\(index).\(link.format.rawValue)")
                progress("Downloading \(name)…")
                do {
                    try await transport.download(url, to: file, maximumBytes: Self.maximumBytes) { _ in }
                } catch {
                    if error == .canceled { throw .canceled }
                    notes.append("\(Self.what(link)) (\(name)) could not be downloaded: \(error.description)")
                    continue
                }
                if Self.needsDraco(file) {
                    notes.append(
                        "\(Self.what(link)) (\(name)) uses Draco compression, which Apple's tools cannot read.")
                    continue
                }
                progress("Converting \(name)…")
                do {
                    let probe = workFolder.appending(path: "probe-\(index)")
                    defer { try? FileManager.default.removeItem(at: probe) }
                    _ = try ModelConverter.extract(file, into: probe)
                } catch {
                    notes.append("\(Self.what(link)) (\(name)) could not be used: \(error.description)")
                    continue
                }
                if ModelConverter.kind(of: file) == .usdz {
                    do {
                        let prepared = try LevelsOfDetail.prepare(
                            candidates: [file], workFolder: workFolder.appending(path: "levels-\(index)"))
                        return PreparedPageModel(
                            working: prepared.working, full: prepared.full, source: link,
                            workingTriangles: prepared.workingTriangles, fullTriangles: prepared.fullTriangles,
                            notes: notes)
                    } catch {
                        notes.append("\(Self.what(link)) (\(name)) could not be prepared: \(error.description)")
                    }
                } else {
                    glbs.append((link, file))
                }
            }
            if let first = glbs.first {
                if Task.isCancelled { throw .canceled }
                progress("Preparing the levels of detail…")
                do {
                    let prepared = try LevelsOfDetail.prepare(
                        candidates: glbs.map(\.file), workFolder: workFolder.appending(path: "levels"))
                    return PreparedPageModel(
                        working: prepared.working, full: prepared.full, source: first.link,
                        workingTriangles: prepared.workingTriangles, fullTriangles: prepared.fullTriangles,
                        notes: notes)
                } catch {
                    notes.append("The page's GLB models could not be prepared: \(error.description)")
                }
            }
            throw .noUsableModel(notes)
        }

        public func prepare(file: URL, workFolder: URL) async throws(ModelPreparationError) -> PreparedModelFile {
            do {
                let prepared = try LevelsOfDetail.prepare(candidates: [file], workFolder: workFolder)
                return PreparedModelFile(
                    working: prepared.working, full: prepared.full, workingTriangles: prepared.workingTriangles,
                    fullTriangles: prepared.fullTriangles)
            } catch {
                throw .noUsableModel(["The model could not be prepared: \(error.description)"])
            }
        }

        /// The link's file name, or its host when it has none.
        static func name(of link: PageModelLink) -> String {
            guard let url = URL(string: link.url) else { return link.url }
            let last = url.lastPathComponent
            return last.isEmpty || last == "/" ? (url.host() ?? link.url) : last
        }

        /// The link in words: "The USDZ from the page's AR link".
        static func what(_ link: PageModelLink) -> String {
            let format = link.format == .usdz ? "USDZ" : "GLB"
            switch link.source {
            case .arLink: return "The \(format) from the page's AR link"
            case .modelViewer: return "The \(format) from the page's 3D viewer"
            case .jsonLD3DModel: return "The \(format) from the page's product record"
            }
        }

        /// Whether a GLB declares `KHR_draco_mesh_compression`, which `usdextract` cannot read.
        static func needsDraco(_ file: URL) -> Bool {
            guard ModelConverter.kind(of: file) == .glb, let handle = try? FileHandle(forReadingFrom: file) else {
                return false
            }
            defer { try? handle.close() }
            guard let header = try? handle.read(upToCount: 20), header.count == 20 else { return false }
            let length = header[12..<16].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
            guard length > 0, length < 64 * 1024 * 1024, let json = try? handle.read(upToCount: length),
                let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any]
            else { return false }
            let used = (object["extensionsUsed"] as? [String] ?? []) + (object["extensionsRequired"] as? [String] ?? [])
            return used.contains("KHR_draco_mesh_compression")
        }
    }
#endif
