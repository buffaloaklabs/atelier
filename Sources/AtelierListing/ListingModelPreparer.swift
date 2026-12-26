#if os(macOS)
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// Fetches a page's own models and prepares the best (decisions 437, 438 and 440): links in P11's order, at most
    /// `maximumCandidates` downloaded, each at most `maximumBytes`. Each USDZ is tried alone; the GLBs that convert are
    /// prepared together as levels of detail, as IKEA's are. A GLB compressed with Draco is first rewritten as a plain
    /// GLB in the work folder (`DracoGLB`, decision 516), since Apple's tools cannot read Draco, and a GLB whose textures are WebP has them rewritten as PNG (`WebPGLB`,
    /// decision 598). A candidate's failure
    /// is a sentence and the next is tried.
    public struct ListingModelPreparer: ModelPreparing {
        public static let maximumCandidates = 8
        public static let maximumBytes: Int64 = 200 * 1024 * 1024

        private let transport: any HTTPTransport

        public init(transport: any HTTPTransport) {
            self.transport = transport
        }

        /// Off the concurrency pool: Apple's tools and USD block their thread (decision 1721).
        public func prepare(
            _ links: [PageModelLink], workFolder: URL, progress: @escaping @Sendable (String) -> Void
        ) async throws(ModelPreparationError) -> PreparedPageModel {
            try await withTaskExecutorPreference(USDWork.executor) {
                () async throws(ModelPreparationError) -> PreparedPageModel in
                try await self.prepared(links, workFolder: workFolder, progress: progress)
            }
        }

        private func prepared(
            _ links: [PageModelLink], workFolder: URL, progress: @escaping @Sendable (String) -> Void
        ) async throws(ModelPreparationError) -> PreparedPageModel {
            let ordered = Array(PageModelLink.preferred(links).prefix(Self.maximumCandidates))
            var notes: [String] = []
            var mayPass = false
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
                let downloaded = workFolder.appending(path: "download-\(index).\(link.format.rawValue)")
                progress("Downloading \(name)…")
                do {
                    try await transport.download(url, to: downloaded, maximumBytes: Self.maximumBytes) { _ in }
                } catch {
                    if error == .canceled { throw .canceled }
                    mayPass = mayPass || error.mayPass
                    notes.append("\(Self.what(link)) (\(name)) could not be downloaded: \(error.description)")
                    continue
                }
                var file = downloaded
                if ModelConverter.kind(of: downloaded) == .glb, DracoGLB.declaresDraco(downloaded) {
                    progress("Decoding \(name)…")
                    let decoded = workFolder.appending(path: "decoded-\(index).glb")
                    do {
                        try DracoGLB.decode(downloaded, to: decoded)
                    } catch {
                        notes.append(
                            "\(Self.what(link)) (\(name)) uses Draco compression and could not be decoded: "
                                + error.description)
                        continue
                    }
                    try? FileManager.default.removeItem(at: downloaded)
                    file = decoded
                }
                if ModelConverter.kind(of: file) == .glb, WebPGLB.declaresWebP(file) {
                    let rewritten = workFolder.appending(path: "png-\(index).glb")
                    do {
                        try WebPGLB.rewrite(file, to: rewritten)
                    } catch {
                        notes.append(
                            "\(Self.what(link)) (\(name)) has WebP textures that could not be rewritten: "
                                + error.description)
                        continue
                    }
                    try? FileManager.default.removeItem(at: file)
                    file = rewritten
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
                            notes: notes + prepared.notes)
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
                        notes: notes + prepared.notes)
                } catch {
                    notes.append("The page's GLB models could not be prepared: \(error.description)")
                }
            }
            throw mayPass ? .notDownloaded(notes) : .noUsableModel(notes)
        }

        public func prepare(file: URL, workFolder: URL) async throws(ModelPreparationError) -> PreparedModelFile {
            try await withTaskExecutorPreference(USDWork.executor) {
                () async throws(ModelPreparationError) -> PreparedModelFile in
                try await self.prepared(file: file, workFolder: workFolder)
            }
        }

        private func prepared(file given: URL, workFolder: URL) async throws(ModelPreparationError) -> PreparedModelFile
        {
            var file = given
            if ModelConverter.kind(of: given) == .glb, DracoGLB.declaresDraco(given) {
                file = workFolder.appending(path: "decoded.glb")
                do {
                    try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
                    try DracoGLB.decode(given, to: file)
                } catch {
                    let reason = (error as? DracoGLBError)?.description ?? error.localizedDescription
                    throw .noUsableModel(["The model uses Draco compression and could not be decoded: \(reason)"])
                }
            }
            if ModelConverter.kind(of: file) == .glb, WebPGLB.declaresWebP(file) {
                let rewritten = workFolder.appending(path: "png.glb")
                do {
                    try FileManager.default.createDirectory(at: workFolder, withIntermediateDirectories: true)
                    try WebPGLB.rewrite(file, to: rewritten)
                } catch {
                    let reason = (error as? DracoGLBError)?.description ?? error.localizedDescription
                    throw .noUsableModel(["The model's WebP textures could not be rewritten: \(reason)"])
                }
                file = rewritten
            }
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
            case .ikeaViewer: return "The \(format) from IKEA's 3D viewer"
            case .loadedByPage: return "The \(format) the page's 3D viewer loaded"
            case .cylindoViewer: return "The \(format) of the page's Cylindo viewer"
            }
        }
    }
#endif
