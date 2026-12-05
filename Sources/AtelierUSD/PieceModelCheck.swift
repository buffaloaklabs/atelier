import AtelierCore
import Foundation
import USDKit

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

    /// Reads the model's meshes (points through every ancestor's transform, as USD composes its `xformOp`s),
    /// honoring `metersPerUnit` and `upAxis`, and compares with `size`. A time-sampled transform cannot be measured.
    public static func check(modelAt url: URL, against size: ItemSize) throws(PieceModelError) -> PieceModelCheck {
        let measured = try measure(modelAt: url)
        let bounds = measured.bounds
        var differences: [String] = []
        for (name, model, piece, more, less) in [
            ("width", bounds.width, size.width, "wider", "narrower"),
            ("depth", bounds.depth, size.depth, "deeper", "shallower"),
            ("height", bounds.height, size.height, "taller", "shorter"),
        ] where abs(model - piece) > tolerance + 1e-9 {
            differences.append(
                "\(name) \(Length.feetAndInches(abs(model - piece))) \(model > piece ? more : less) than the piece")
        }
        return PieceModelCheck(bounds: bounds, differences: differences, convertedFromZUp: measured.zUp)
    }

    /// The model's bounding box in meters, Y up, and whether it was Z up.
    static func measure(modelAt url: URL) throws(PieceModelError) -> (
        min: SIMD3<Double>, max: SIMD3<Double>, bounds: ItemSize, zUp: Bool
    ) {
        let stage: USDStage
        do {
            stage = try USDStage.open(url)
        } catch {
            throw .unreadable(String(describing: error))
        }
        let zUp = stage.upAxis.description.uppercased() == "Z"
        let scale = stage.metersPerUnit > 0 && stage.metersPerUnit.isFinite ? stage.metersPerUnit : 1
        var low = SIMD3<Double>(repeating: .infinity)
        var high = SIMD3<Double>(repeating: -.infinity)
        var meshes = 0
        for prim in stage.allDescendants where prim.isSchema(USDToken("Mesh")) {
            guard let points: USDArray<USDValue.Vec3f> = prim.attribute(named: USDToken("points")).value(),
                !points.isEmpty
            else { continue }
            let matrix = try worldMatrix(of: prim)
            meshes += 1
            for point in points {
                var world = transform(SIMD3(Double(point.x), Double(point.y), Double(point.z)), matrix) * scale
                if zUp { world = SIMD3(world.x, world.z, -world.y) }
                low = pointwiseMin(low, world)
                high = pointwiseMax(high, world)
            }
        }
        guard meshes > 0 else { throw .noMeshes }
        let extent = high - low
        return (low, high, ItemSize(width: extent.x, depth: extent.z, height: extent.y), zUp)
    }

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

/// Why a model's size could not be measured.
public enum PieceModelError: Error, Sendable, Equatable, CustomStringConvertible {
    case unreadable(String)
    case noMeshes
    case unsupportedTransform(String)

    public var description: String {
        switch self {
        case .unreadable(let reason): "The model could not be read: \(reason)"
        case .noMeshes: "The model holds no meshes, so its size could not be measured."
        case .unsupportedTransform(let reason): "This model's size could not be measured: \(reason)."
        }
    }
}
