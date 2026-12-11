#if os(macOS)
    import Foundation

    /// GLB and USDZ models through Apple's own USD tools, with no new dependency (decision 437): `usdextract` unpacks
    /// either into a folder of USD layers and textures, `usdzip --arkitAsset` packs the root layer into a USDZ that
    /// RealityKit reads, and `usdchecker --arkit` must pass, as must `PieceModelCheck.outsideReferences`. Each tool runs
    /// at most 120 s; what it prints is kept for an error with every path shortened to its file's name.
    public enum ModelConverter {
        /// How long one tool may run: 120 s.
        public static let toolTimeout: TimeInterval = 120

        /// What a file holds, by its first bytes.
        public enum Kind: Sendable, Equatable {
            case glb, usdz
        }

        /// `glb` for a file beginning `glTF`, `usdz` for one beginning with the zip signature, else `nil`.
        public static func kind(of url: URL) -> Kind? {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            guard let head = try? handle.read(upToCount: 4), head.count == 4 else { return nil }
            if head == Data("glTF".utf8) { return .glb }
            if head == Data([0x50, 0x4B, 0x03, 0x04]) { return .usdz }
            return nil
        }

        /// Unpacks `source` (a GLB or a USDZ, told by its first bytes, not its name) into `folder` with `usdextract`,
        /// and returns the root layer, its textures written beside it, settled by `ModelRoot.settle(layerAt:)`. Refuses a
        /// root layer that refers to anything outside the folder.
        public static func extract(_ source: URL, into given: URL) throws(ModelConversionError) -> URL {
            try extractNoting(source, into: given).root
        }

        /// `extract(_:into:)`, with a sentence for each thing `ModelRoot.settle(layerAt:)` left as it was, and for a
        /// layer it could not settle, which is then used as `usdextract` wrote it (decision 595).
        public static func extractNoting(_ source: URL, into given: URL) throws(ModelConversionError) -> (
            root: URL, notes: [String]
        ) {
            guard let kind = kind(of: source) else { throw .notAModel }
            do {
                try FileManager.default.createDirectory(at: given, withIntermediateDirectories: true)
            } catch {
                throw .toolFailed(
                    tool: "usdextract", reason: "its folder could not be made: \(error.localizedDescription)")
            }
            // The folder's real path: under a link (`/var` is `/private/var`), `usdextract` cannot write a GLB's
            // textures relative to the layer, and names them inside the source file by its absolute path instead.
            // `realpath`, since `resolvingSymlinksInPath` turns `/private/var` back into `/var`. The source is removed
            // once extracted: the textures are written beside the layer.
            let folder =
                given.withUnsafeFileSystemRepresentation { path in
                    path.flatMap { realpath($0, nil) }.map { resolved in
                        defer { free(resolved) }
                        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
                    }
                } ?? given
            let staging = folder.appending(path: ".source-\(UUID().uuidString)")
            do {
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
            } catch {
                throw .toolFailed(
                    tool: "usdextract", reason: "its folder could not be made: \(error.localizedDescription)")
            }
            defer { try? FileManager.default.removeItem(at: staging) }
            let stem = "model"
            let input = staging.appending(path: "\(stem).\(kind == .glb ? "glb" : "usdz")")
            do {
                try FileManager.default.linkItem(at: source.resolvingSymlinksInPath(), to: input)
            } catch {
                do {
                    try FileManager.default.copyItem(at: source.resolvingSymlinksInPath(), to: input)
                } catch {
                    throw .toolFailed(
                        tool: "usdextract", reason: "the model could not be copied in: \(error.localizedDescription)")
                }
            }
            _ = try run("usdextract", [input.path, "--out", folder.path], in: folder, names: [staging, folder])
            let layers = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
                .filter { ["usdc", "usda", "usd"].contains(($0 as NSString).pathExtension.lowercased()) }
                .sorted()
            // A USDZ's root layer is its first entry, which `usdextract` keeps by name (the review's M9).
            let first = kind == .usdz ? firstZipEntryName(of: input).flatMap { layers.contains($0) ? $0 : nil } : nil
            guard
                let name = first ?? layers.first(where: { ($0 as NSString).deletingPathExtension == stem })
                    ?? layers.first
            else {
                throw .toolFailed(tool: "usdextract", reason: "it wrote no USD layer")
            }
            let root = folder.appending(path: name)
            let outside = PieceModelCheck.outsideReferences(of: root)
            if !outside.isEmpty { throw .referencesOutside(outside) }
            // A default prim holding the model, and the units and up axis written (decision 595). A layer that cannot be
            // settled is used as it is, which the check and Apple's tools then judge.
            do {
                return (root, try ModelRoot.settle(layerAt: root).notes)
            } catch {
                return (root, ["The model was used as it is, since it could not be given a default prim: \(error)"])
            }
        }

        /// Packs `root` and everything it uses into `usdz` with `usdzip --arkitAsset`, then checks it with `usdchecker
        /// --arkit` and `PieceModelCheck.outsideReferences`; a failure removes the file.
        public static func package(root: URL, to usdz: URL) throws(ModelConversionError) {
            try? FileManager.default.removeItem(at: usdz)
            let folder = root.deletingLastPathComponent()
            let names = [folder, usdz.deletingLastPathComponent()]
            do throws(ModelConversionError) {
                // `./`, so a layer named like an option (`-h.usda`) is read as a file (the review's M9).
                _ = try run(
                    "usdzip", [usdz.path, "--arkitAsset", "./" + root.lastPathComponent], in: folder, names: names)
                let checked = try run(
                    "usdchecker", ["--arkit", usdz.path], in: folder, names: names, allowFailure: true)
                if checked.status != 0 {
                    let lines = checked.output.split(whereSeparator: \.isNewline).map(String.init)
                    let reason = lines.last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? "it failed"
                    throw .checkFailed(reason)
                }
                let outside = PieceModelCheck.outsideReferences(of: usdz)
                if !outside.isEmpty { throw .referencesOutside(outside) }
            } catch {
                try? FileManager.default.removeItem(at: usdz)
                throw error
            }
        }

        /// The name of a zip archive's first entry, from its first local file header; `nil` when it has none.
        static func firstZipEntryName(of url: URL) -> String? {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            guard let header = try? handle.read(upToCount: 30), header.count == 30,
                header.starts(with: [0x50, 0x4B, 0x03, 0x04])
            else { return nil }
            let length = Int(header[26]) | Int(header[27]) << 8
            guard length > 0, let name = try? handle.read(upToCount: length), name.count == length else { return nil }
            return String(data: name, encoding: .utf8)
        }

        /// `source` converted to a checked USDZ at `usdz`, through a work folder made and removed here.
        public static func convert(_ source: URL, to usdz: URL) throws(ModelConversionError) {
            let work = FileManager.default.temporaryDirectory.appending(
                path: "DrawingRoom-convert-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: work) }
            let root = try extract(source, into: work)
            try package(root: root, to: usdz)
        }

        // MARK: Running a tool

        struct ToolResult {
            var status: Int32
            var output: String
        }

        /// Runs `/usr/bin/<tool>` with `arguments` in `folder`, bounded by `toolTimeout`, its output and errors read
        /// from files and shortened: every path in `names` becomes its last component, and the home folder `~`.
        static func run(
            _ tool: String, _ arguments: [String], in folder: URL, names: [URL], allowFailure: Bool = false
        ) throws(ModelConversionError) -> ToolResult {
            let log = FileManager.default.temporaryDirectory.appending(path: "DrawingRoom-\(tool)-\(UUID().uuidString)")
            FileManager.default.createFile(atPath: log.path, contents: nil)
            defer { try? FileManager.default.removeItem(at: log) }
            guard let handle = try? FileHandle(forWritingTo: log) else {
                throw .toolFailed(tool: tool, reason: "its output could not be kept")
            }
            let finished = DispatchSemaphore(value: 0)
            func makeProcess() -> Process {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/\(tool)")
                process.arguments = arguments
                process.currentDirectoryURL = folder
                process.standardOutput = handle
                process.standardError = handle
                process.standardInput = FileHandle.nullDevice
                process.terminationHandler = { _ in finished.signal() }
                return process
            }
            var process = makeProcess()
            do {
                try process.run()
            } catch {
                // A launch can fail once under load (`posix_spawn` answering "Bad address" while many tests start
                // processes at once): it is tried again once, with a fresh process.
                process = makeProcess()
                do {
                    try process.run()
                } catch {
                    try? handle.close()
                    throw .toolFailed(tool: tool, reason: "it could not be started: \(error.localizedDescription)")
                }
            }
            if finished.wait(timeout: .now() + toolTimeout) == .timedOut {
                process.terminate()
                _ = finished.wait(timeout: .now() + 5)
                try? handle.close()
                throw .timedOut(tool: tool)
            }
            try? handle.close()
            let raw = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
            let output = shortened(String(raw.suffix(8_000)), names: names)
            if process.terminationStatus != 0 && !allowFailure {
                let lines = output.split(whereSeparator: \.isNewline).map(String.init)
                let reason = lines.last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                throw .toolFailed(tool: tool, reason: reason ?? "it exited with status \(process.terminationStatus)")
            }
            return ToolResult(status: process.terminationStatus, output: output)
        }

        static func shortened(_ text: String, names: [URL]) -> String {
            var text = text
            for url in names.sorted(by: { $0.path.count > $1.path.count }) {
                for path in Set([url.path, url.resolvingSymlinksInPath().path]) where path.count > 1 {
                    text = text.replacingOccurrences(of: path + "/", with: "")
                    text = text.replacingOccurrences(of: path, with: url.lastPathComponent)
                }
            }
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            return text.replacingOccurrences(of: home, with: "~")
        }
    }
#endif

/// Why a model could not be converted or checked.
public enum ModelConversionError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The file is neither a GLB nor a USDZ.
    case notAModel
    case toolFailed(tool: String, reason: String)
    case timedOut(tool: String)
    /// `usdchecker --arkit` refused the package: its last line.
    case checkFailed(String)
    case referencesOutside([String])
    /// Every point of the converted model is in one place, as when its meshes were compressed in a way the tools could
    /// not read (decision 516).
    case noExtent

    public var description: String {
        switch self {
        case .notAModel: "The file is not a GLB or USDZ model."
        case .toolFailed(let tool, let reason): "\(tool) could not convert the model: \(reason)"
        case .timedOut(let tool): "\(tool) took longer than two minutes and was stopped."
        case .checkFailed(let reason): "The converted model did not pass Apple's check: \(reason)"
        case .referencesOutside(let paths):
            "The model refers to files outside itself (\(paths.prefix(3).joined(separator: ", "))), so it is refused."
        case .noExtent:
            "The converted model has no size: every point is in one place, so its geometry was not read and it is refused."
        }
    }
}
