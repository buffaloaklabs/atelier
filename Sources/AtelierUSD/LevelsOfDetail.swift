#if os(macOS)
    import Foundation

    /// A model's levels of detail from one or several candidate files (decision 438): the working model, about
    /// `workingTriangles`, which the export and the send use, and the full one kept beside it when there is more.
    public enum LevelsOfDetail {
        /// The working model's budget: 50,000 triangles.
        public static let workingTriangles = 50_000
        /// A model above this many triangles is simplified to `workingTriangles` and kept as the full one: 60,000.
        public static let simplifyAbove = 60_000

        /// The models prepared, as USDZ files in the work folder, and their triangle counts.
        public struct PreparedModels: Sendable, Equatable {
            public var working: URL
            public var full: URL?
            public var workingTriangles: Int
            public var fullTriangles: Int?
        }

        /// Prepares `candidates` (GLB or USDZ files of the same product, such as a page's levels of detail): the one
        /// with most triangles is the full model; the one with most triangles at or below `simplifyAbove` is the
        /// working model, else the smallest simplified to `workingTriangles`. One candidate at or below
        /// `simplifyAbove` is the working model alone.
        public static func prepare(candidates: [URL], workFolder: URL) throws(ModelConversionError) -> PreparedModels {
            guard !candidates.isEmpty else { throw .notAModel }
            var extracted: [(root: URL, triangles: Int)] = []
            for (index, candidate) in candidates.enumerated() {
                let root = try ModelConverter.extract(candidate, into: workFolder.appending(path: "candidate-\(index)"))
                let triangles: Int
                do {
                    triangles = try ModelStatistics.triangles(modelAt: root)
                } catch {
                    throw .toolFailed(tool: "usdextract", reason: error.description)
                }
                extracted.append((root, triangles))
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
            }
            let workingFile = workFolder.appending(path: "working.usdz")
            try ModelConverter.package(root: working.root, to: workingFile)
            guard largest.triangles > working.triangles else {
                return PreparedModels(
                    working: workingFile, full: nil, workingTriangles: working.triangles, fullTriangles: nil)
            }
            let fullFile = workFolder.appending(path: "full.usdz")
            try ModelConverter.package(root: largest.root, to: fullFile)
            return PreparedModels(
                working: workingFile, full: fullFile, workingTriangles: working.triangles,
                fullTriangles: largest.triangles)
        }
    }
#endif
