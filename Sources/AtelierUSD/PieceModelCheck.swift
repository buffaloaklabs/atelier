import AtelierCore
import Foundation
import USDKit

/// What a model measures, apart from any piece: its bounds in meters with Y up. It depends only on the file, so the
/// studio keeps it while the file is unchanged and compares it with the piece's size each time (decision 315).
public struct PieceModelMeasurement: Sendable, Equatable {
    /// Width along x, depth along z, height along y.
    public var bounds: ItemSize
    /// Set when the file is Z up and was turned to Y up, so its front may need checking.
    public var convertedFromZUp: Bool

    public init(bounds: ItemSize, convertedFromZUp: Bool) {
        self.bounds = bounds
        self.convertedFromZUp = convertedFromZUp
    }
}

/// A USDZ model's bounds in meters with Y up, against a piece's size (decision 312): the spec flags a model more than
/// 2 cm off the piece's size in any dimension.
public struct PieceModelCheck: Sendable, Equatable {
    /// 0.02 m: a model's bounds may differ from the piece's size by this much in each dimension unflagged.
    public static let tolerance = 0.02

    /// The model's bounds in meters with Y up: width along x, depth along z, height along y.
    public var bounds: ItemSize
    /// Each dimension beyond `tolerance`, in words ("depth 1′ 0″ deeper than the piece").
    public var differences: [String]
    /// Set when the file is Z up and was turned to Y up, so its front may need checking.
    public var convertedFromZUp: Bool

    public var isFlagged: Bool { !differences.isEmpty }

    public init(bounds: ItemSize, differences: [String], convertedFromZUp: Bool) {
        self.bounds = bounds
        self.differences = differences
        self.convertedFromZUp = convertedFromZUp
    }

    /// `measurement` compared with `size`: each dimension more than `tolerance` off, in words.
    public init(_ measurement: PieceModelMeasurement, against size: ItemSize) {
        let bounds = measurement.bounds
        var differences: [String] = []
        for (name, model, piece, more, less) in [
            ("width", bounds.width, size.width, "wider", "narrower"),
            ("depth", bounds.depth, size.depth, "deeper", "shallower"),
            ("height", bounds.height, size.height, "taller", "shorter"),
        ] where abs(model - piece) > PieceModelCheck.tolerance + 1e-9 {
            differences.append(
                "\(name) \(Length.feetAndInches(abs(model - piece))) \(model > piece ? more : less) than the piece")
        }
        self.init(bounds: bounds, differences: differences, convertedFromZUp: measurement.convertedFromZUp)
    }

    /// `measurement(modelAt:)` compared with `size`.
    public static func check(modelAt url: URL, against size: ItemSize) throws(PieceModelError) -> PieceModelCheck {
        PieceModelCheck(try measurement(modelAt: url), against: size)
    }

    /// Reads the meshes under the prim the export references (the `defaultPrim`, else the first root prim with a mesh), their
    /// points through every ancestor's transform as USD composes its `xformOp`s, honoring `metersPerUnit` and
    /// `upAxis`. Refuses a model that refers to any file outside its own folder or package (decision 315), and a
    /// time-sampled transform, which cannot be measured.
    public static func measurement(modelAt url: URL) throws(PieceModelError) -> PieceModelMeasurement {
        let measured = try measure(modelAt: url)
        return PieceModelMeasurement(bounds: measured.bounds, convertedFromZUp: measured.zUp)
    }

    /// What the export needs: the bounds' corners in meters, Y up, the bounds, the turn, and the prim to reference.
    static func measure(modelAt url: URL) throws(PieceModelError) -> (
        min: SIMD3<Double>, max: SIMD3<Double>, bounds: ItemSize, zUp: Bool, root: USDLayer.Path, usedFirstRoot: Bool
    ) {
        USDWork.begin()
        defer { USDWork.end() }
        let outside = outsideReferences(of: url)
        if !outside.isEmpty { throw .referencesOutside(outside) }
        let stage: USDStage
        do {
            stage = try USDStage.open(url)
        } catch {
            throw .unreadable(String(describing: error))
        }
        let (root, usedFirstRoot) = try referencedPrim(in: stage)
        let zUp = stage.upAxis.description.uppercased() == "Z"
        var low = SIMD3<Double>(repeating: .infinity)
        var high = SIMD3<Double>(repeating: -.infinity)
        let meshes = try eachMesh(in: stage, under: root) { points, _, _ in
            for world in points {
                low = pointwiseMin(low, world)
                high = pointwiseMax(high, world)
            }
        }
        guard meshes > 0 else { throw .noMeshes }
        let extent = high - low
        return (low, high, ItemSize(width: extent.x, depth: extent.z, height: extent.y), zUp, root, usedFirstRoot)
    }

    /// Calls `body` with each mesh under `root`: its points in meters with Y up, through every ancestor's transform,
    /// and its face counts and indices; returns how many meshes had points.
    static func eachMesh(
        in stage: USDStage, under root: USDLayer.Path,
        _ body: ([SIMD3<Double>], [Int32], [Int32]) -> Void
    ) throws(PieceModelError) -> Int {
        let zUp = stage.upAxis.description.uppercased() == "Z"
        let scale = stage.metersPerUnit > 0 && stage.metersPerUnit.isFinite ? stage.metersPerUnit : 1
        var meshes = 0
        for prim in stage.allDescendants where prim.path.hasPrefix(root) && prim.isSchema(USDToken("Mesh")) {
            guard let points: USDArray<USDValue.Vec3f> = prim.attribute(named: USDToken("points")).value(),
                !points.isEmpty
            else { continue }
            let matrix = try worldMatrix(of: prim)
            meshes += 1
            var world: [SIMD3<Double>] = []
            world.reserveCapacity(points.count)
            for point in points {
                var placed = transform(SIMD3(Double(point.x), Double(point.y), Double(point.z)), matrix) * scale
                if zUp { placed = SIMD3(placed.x, placed.z, -placed.y) }
                world.append(placed)
            }
            let counts: USDArray<Int32>? = prim.attribute(named: USDToken("faceVertexCounts")).value()
            let indices: USDArray<Int32>? = prim.attribute(named: USDToken("faceVertexIndices")).value()
            body(world, counts.map { Array($0) } ?? [], indices.map { Array($0) } ?? [])
        }
        return meshes
    }

    /// The prim a model is referenced through: its `defaultPrim`, else its first root prim with a mesh under it, else
    /// its first root prim (`true` for either fallback). A root prim of materials alone is passed over (decision 595).
    static func referencedPrim(in stage: USDStage) throws(PieceModelError) -> (USDLayer.Path, Bool) {
        if let prim = stage.defaultPrim { return (prim.path, false) }
        let descendants = stage.allDescendants
        let roots = descendants.filter { $0.parent?.path == .absoluteRoot }
        guard let first = roots.first else { throw .noMeshes }
        let meshes = descendants.filter { $0.isSchema(USDToken("Mesh")) }.map(\.path)
        let withMesh = roots.first { root in meshes.contains { $0.hasPrefix(root.path) } }
        return ((withMesh ?? first).path, true)
    }

    // MARK: Files outside the model

    /// Every asset path in the model's layers that leads outside the model's own folder (a plain layer file) or
    /// package (a USDZ): an absolute path, a URL, a `..`, or a relative path whose file resolves through a symbolic
    /// link to somewhere else. Read from the layers themselves (sublayers, references and payloads, also inside
    /// variants, and asset-valued attributes), following relative layers inside, so nothing outside is ever opened.
    /// The packager would copy such a file into an exported USDZ (decision 315).
    public static func outsideReferences(of url: URL) -> [String] {
        USDWork.begin()
        defer { USDWork.end() }
        let folder = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        let isPackage = url.pathExtension.lowercased() == "usdz"
        var outside: [String] = []
        var queue: [(identifier: String, directory: String)] = [(url.path, "")]
        var seen: Set<String> = []
        while let (identifier, directory) = queue.popLast() {
            guard seen.insert(identifier).inserted, let layer = try? USDLayer.open(identifier) else { continue }
            for path in assetPaths(in: layer) where !path.isEmpty {
                let components = path.split(separator: "/", omittingEmptySubsequences: false)
                if path.hasPrefix("/") || path.hasPrefix("~") || path.contains(":") || components.contains("..") {
                    outside.append(path)
                    continue
                }
                let relative = directory.isEmpty ? path : "\(directory)/\(path)"
                let nested: String
                if isPackage {
                    nested = "\(url.path)[\(relative)]"
                } else {
                    let file = URL(fileURLWithPath: folder).appending(path: relative)
                    let resolved = file.resolvingSymlinksInPath().standardizedFileURL.path
                    guard resolved.hasPrefix(folder + "/") else {
                        outside.append(path)
                        continue
                    }
                    nested = resolved
                }
                if ["usd", "usda", "usdc", "usdz"].contains((path as NSString).pathExtension.lowercased()) {
                    queue.append((nested, (relative as NSString).deletingLastPathComponent))
                }
            }
        }
        return Array(Set(outside)).sorted()
    }

    /// The asset paths a layer names: its sublayers, and for every prim spec (variants included) its references,
    /// payloads and asset-valued attributes.
    private static func assetPaths(in layer: USDLayer) -> [String] {
        var paths = layer.subLayerPaths.map(\.authoredPath)
        var specs = layer.prim(at: .absoluteRoot)?.children ?? []
        while let spec = specs.popLast() {
            specs += spec.children
            for name in spec.variantSetNames {
                for variant in spec.variantNames(in: name) {
                    let variantPath = spec.path.appending(variantSet: name, variant: variant)
                    if let variantSpec = layer.prim(at: variantPath) { specs.append(variantSpec) }
                }
            }
            paths += (spec.references ?? []).compactMap(\.assetPath)
            paths += (spec.payloads ?? []).compactMap(\.assetPath)
            for attribute in spec.attributes {
                let path = spec.path.appending(property: attribute.name)
                guard let value = layer.field(at: path, name: USDToken("default")) else { continue }
                if let asset = value.value(as: USDLayer.AssetPath.self) {
                    paths.append(asset.authoredPath)
                } else {
                    // An array of asset paths has no typed reader; its text form writes each as `@path@`.
                    paths += assetTexts(in: String(describing: value))
                }
            }
        }
        return paths
    }

    /// Every `@path@` in a value's text form.
    private static func assetTexts(in text: String) -> [String] {
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return [] }
        return stride(from: 1, to: parts.count - 1, by: 2).map { String(parts[$0]) }
    }

    // MARK: Transforms

    /// The prim's local-to-stage matrix, rows as USD writes them: a point is `[x y z 1] × M`.
    private static func worldMatrix(of prim: USDPrim) throws(PieceModelError) -> [[Double]] {
        var matrix: [[Double]] = (0..<4).map { row in (0..<4).map { $0 == row ? 1 : 0 } }
        var current: USDPrim? = prim
        while let node = current, node.path != .absoluteRoot {
            for operation in node.transformOperations where operation.hasTimeSamples {
                throw .unsupportedTransform("\(node.path.description) has a time-sampled \(operation.name.description)")
            }
            if let local = node.transform() {
                let rows = (0..<4).map { row in (0..<4).map { local[row][$0] } }
                matrix = multiply(matrix, rows)
            }
            current = node.parent
        }
        return matrix
    }

    private static func multiply(_ a: [[Double]], _ b: [[Double]]) -> [[Double]] {
        (0..<4).map { row in (0..<4).map { column in (0..<4).reduce(0) { $0 + a[row][$1] * b[$1][column] } } }
    }

    private static func transform(_ point: SIMD3<Double>, _ m: [[Double]]) -> SIMD3<Double> {
        let v = [point.x, point.y, point.z, 1]
        let out = (0..<4).map { column in (0..<4).reduce(0) { $0 + v[$1] * m[$1][column] } }
        return SIMD3(out[0] / out[3], out[1] / out[3], out[2] / out[3])
    }
}

/// Why a model's size could not be measured, or why it is not used.
public enum PieceModelError: Error, Sendable, Equatable, CustomStringConvertible {
    case unreadable(String)
    case noMeshes
    case unsupportedTransform(String)
    /// The model refers to these files outside its own folder or package; an export would carry them (decision 315).
    case referencesOutside([String])

    public var description: String {
        switch self {
        case .unreadable(let reason): "The model could not be read: \(reason)"
        case .noMeshes: "The model holds no meshes, so its size could not be measured."
        case .unsupportedTransform(let reason): "This model's size could not be measured: \(reason)."
        case .referencesOutside(let paths):
            "The model refers to files outside it (\(paths.joined(separator: ", "))), so it is not used: an export "
                + "would carry them."
        }
    }
}
