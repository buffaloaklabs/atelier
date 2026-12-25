#if os(macOS)
    import Foundation

    /// A model's levels of detail from one or several candidate files (decision 438): the working model, about
    /// `workingTriangles`, which the export and the send use, and the full one kept beside it when there is more.
    public enum LevelsOfDetail {
        /// The working model's budget: 50,000 triangles.
        public static let workingTriangles = 50_000
        /// A model above this many triangles is simplified to `workingTriangles` and kept as the full one: 60,000.
        public static let simplifyAbove = 60_000
        /// A candidate whose bounds are no larger than this in every direction has no size and is refused: 0.1 mm
        /// (decision 516). An undecoded Draco GLB converts to points all at the origin.
        public static let smallestExtent = 0.0001

        /// The models prepared, as USDZ files in the work folder, and their triangle counts.
        public struct PreparedModels: Sendable, Equatable {
            public var working: URL
            public var full: URL?
            public var workingTriangles: Int
            public var fullTriangles: Int?
            /// What preparation left as it was, as sentences: textures (decision 595), and a working model over
            /// `simplifyAbove` (decision 1608).
            public var notes: [String] = []
        }

        /// Prepares `candidates` (GLB or USDZ files of the same product, such as a page's levels of detail): the one
        /// with most triangles is the full model; the one with most triangles at or below `simplifyAbove` is the
        /// working model, else the smallest simplified to `workingTriangles`. One candidate at or below
        /// `simplifyAbove` is the working model alone. A candidate whose points are all in one place is refused.
        public static func prepare(candidates: [URL], workFolder: URL) throws(ModelConversionError) -> PreparedModels {
            guard !candidates.isEmpty else { throw .notAModel }
            var extracted: [(root: URL, triangles: Int)] = []
            var notes: [String] = []
            for (index, candidate) in candidates.enumerated() {
                let (root, settled) = try ModelConverter.extractNoting(
                    candidate, into: workFolder.appending(path: "candidate-\(index)"))
                notes += settled
                let summary: ModelStatistics.Summary
                do {
                    summary = try ModelStatistics.summary(modelAt: root)
                } catch {
                    throw .toolFailed(tool: "usdextract", reason: error.description)
                }
                guard max(summary.extent.x, summary.extent.y, summary.extent.z) > smallestExtent else {
                    throw .noExtent
                }
                extracted.append((root, summary.triangles))
            }
            let largest = extracted.max { $0.triangles < $1.triangles }!
            let working: (root: URL, triangles: Int)
            if let small = extracted.filter({ $0.triangles <= simplifyAbove }).max(by: { $0.triangles < $1.triangles })
            {
                working = small
            } else {
                let smallest = extracted.min { $0.triangles < $1.triangles }!
                let copy = workFolder.appending(path: "simplified")
                do {
                    try? FileManager.default.removeItem(at: copy)
                    try FileManager.default.copyItem(at: smallest.root.deletingLastPathComponent(), to: copy)
                } catch {
                    throw .toolFailed(tool: "simplifier", reason: error.localizedDescription)
                }
                let root = copy.appending(path: smallest.root.lastPathComponent)
                let result = try MeshSimplifier.simplify(extractedRoot: root, toTriangles: workingTriangles)
                working = (root, result.after)
                if result.keptWhole > 0, result.after > simplifyAbove {
                    notes.append(
                        "Part of this model could not be simplified without spoiling its look, so it keeps "
                            + "\(grouped(result.after)) triangles, over the usual \(grouped(simplifyAbove)). "
                            + "The room may draw slowly in 3D and on Vision Pro.")
                }
            }
            let workingFile = workFolder.appending(path: "working.usdz")
            try ModelConverter.package(root: working.root, to: workingFile)
            guard largest.triangles > working.triangles else {
                return PreparedModels(
                    working: workingFile, full: nil, workingTriangles: working.triangles, fullTriangles: nil,
                    notes: notes)
            }
            let fullFile = workFolder.appending(path: "full.usdz")
            try ModelConverter.package(root: largest.root, to: fullFile)
            return PreparedModels(
                working: workingFile, full: fullFile, workingTriangles: working.triangles,
                fullTriangles: largest.triangles, notes: notes)
        }

        /// What a sheet says of a model it is about to use, or uses, with more than `simplifyAbove` triangles, whichever
        /// way it came: generated, retextured, captured or a file (decision 1782); `nil` for one with no more.
        public static func heavyNote(triangles: Int) -> String? {
            guard triangles > simplifyAbove else { return nil }
            return "This model has \(grouped(triangles)) triangles, over the usual \(grouped(simplifyAbove)). "
                + "The room may draw slowly in 3D and on Vision Pro."
        }

        /// `count` as an American reader writes it: 67,500.
        private static func grouped(_ count: Int) -> String {
            count.formatted(.number.locale(Locale(identifier: "en_US")))
        }
    }
#endif
