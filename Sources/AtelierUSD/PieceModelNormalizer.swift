import AtelierCore
import Foundation
import USDKit

/// A model's shape from above, read from its meshes in meters with Y up: its footprint (the hull of its points and its
/// lowest and highest y) and its triangles projected onto x–z, for `PlanOutline` (decisions 422 and 423).
public struct PieceModelShape: Sendable {
    public var footprint: ModelFootprint
    /// Each face fanned into triangles, x and z only.
    public var triangles: [(Vec2, Vec2, Vec2)]

    public init(footprint: ModelFootprint, triangles: [(Vec2, Vec2, Vec2)]) {
        self.footprint = footprint
        self.triangles = triangles
    }

    /// The model's x–z bounds.
    public var bounds: (min: Vec2, max: Vec2) { footprint.bounds(turnedBy: 0) }

    /// The plan outline of the model, fitted to a piece of `size` from the bounds of all its points (`bounds`), as the
    /// export fits the model to an item and the studio fits a pending outline (decision 421), or `nil` when none can be
    /// traced or it would not be a valid outline.
    public func planOutline(fittedTo size: ItemSize) -> [Vec2]? {
        guard let traced = PlanOutline.trace(triangles: triangles) else { return nil }
        let fitted = PlanOutline.fitted(traced, from: bounds, to: size)
        return Piece.outlineProblems(fitted, size: size).isEmpty ? fitted : nil
    }
}

extension PieceModelCheck {
    /// The model's shape from above: the prim the export references, as `measurement(modelAt:)` reads it.
    public static func shape(modelAt url: URL) throws(PieceModelError) -> PieceModelShape {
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
        let (root, _) = try referencedPrim(in: stage)
        var plan: [Vec2] = []
        var triangles: [(Vec2, Vec2, Vec2)] = []
        var bottom = Double.infinity
        var top = -Double.infinity
        let meshes = try eachMesh(in: stage, under: root) { points, counts, indices in
            let flat = points.map { Vec2(x: $0.x, z: $0.z) }
            plan += flat
            for point in points {
                bottom = min(bottom, point.y)
                top = max(top, point.y)
            }
            var start = 0
            for count in counts.map(Int.init) {
                defer { start += count }
                guard count >= 3, start + count <= indices.count else { continue }
                let face = indices[start..<(start + count)].map(Int.init)
                guard face.allSatisfy({ flat.indices.contains($0) }) else { continue }
                for corner in 1..<(count - 1) {
                    triangles.append((flat[face[0]], flat[face[corner]], flat[face[corner + 1]]))
                }
            }
        }
        guard meshes > 0 else { throw .noMeshes }
        return PieceModelShape(footprint: ModelFootprint(points: plan, bottom: bottom, top: top), triangles: triangles)
    }
}

/// Writes a model turned about +Y, centered on x and z and standing on y = 0, as a new USDZ (decision 423): a stage
/// whose default prim `/Piece` holds the turn and the move, over `Asset`, which references the model's own prim, so the
/// model's meshes, materials and textures are carried into the package untouched rather than rewritten. A Z-up model is
/// turned to Y up and a model in other units scaled to meters on the way, as the export does (decision 312).
public enum PieceModelNormalizer {
    /// Writes `source` turned by `yawDegrees` (counterclockwise from above, so a front at +z faces +x after 90) to
    /// `url`, which must end `.usdz`; written beside it and renamed into place. With `size`, the turned model is then
    /// scaled along each axis so its bounds are that size, as a generated model's are to its listing's dimensions
    /// (decision 439); `/Piece` then holds the move and that scale over `/Piece/Turned`, which holds the turn. Returns
    /// the written model's measurement, read back from the file.
    @discardableResult
    /// The scale along each axis that makes the model at `source`, turned by `yawDegrees`, `size`: the same fit
    /// `write` applies (decision 552).
    public static func fit(modelAt source: URL, turnedBy yawDegrees: Double, to size: ItemSize)
        throws(PieceModelNormalizeError) -> SIMD3<Double>
    {
        let measured: (min: SIMD3<Double>, max: SIMD3<Double>)
        let shape: PieceModelShape
        do throws(PieceModelError) {
            let m = try PieceModelCheck.measure(modelAt: source)
            measured = (m.min, m.max)
            shape = try PieceModelCheck.shape(modelAt: source)
        } catch {
            throw .model(error)
        }
        return fit(
            turned: shape.footprint.bounds(turnedBy: yawDegrees), height: measured.max.y - measured.min.y, to: size)
    }

    static func fit(turned: (min: Vec2, max: Vec2), height: Double, to size: ItemSize) -> SIMD3<Double> {
        var fit = SIMD3<Double>(1, 1, 1)
        let extent = SIMD3(turned.max.x - turned.min.x, height, turned.max.z - turned.min.z)
        let wanted = SIMD3(size.width, size.height, size.depth)
        for axis in 0..<3 where extent[axis] > 1e-9 && wanted[axis] > 0 { fit[axis] = wanted[axis] / extent[axis] }
        return fit
    }

    public static func write(
        modelAt source: URL, turnedBy yawDegrees: Double, scaledTo size: ItemSize? = nil, to url: URL
    ) throws(PieceModelNormalizeError) -> PieceModelMeasurement {
        guard url.pathExtension.lowercased() == "usdz" else { throw .writeFailed(url.path, "it does not end .usdz") }
        USDWork.begin()
        defer { USDWork.end() }
        let measured:
            (
                min: SIMD3<Double>, max: SIMD3<Double>, bounds: ItemSize, zUp: Bool, root: USDLayer.Path,
                usedFirstRoot: Bool, triangles: Int
            )
        let shape: PieceModelShape
        do throws(PieceModelError) {
            measured = try PieceModelCheck.measure(modelAt: source)
            shape = try PieceModelCheck.shape(modelAt: source)
        } catch {
            throw .model(error)
        }
        let metersPerUnit =
            (try? USDStage.open(source).metersPerUnit).flatMap { $0 > 0 && $0.isFinite ? $0 : nil } ?? 1
        let turned = shape.footprint.bounds(turnedBy: yawDegrees)
        let center = (turned.min + turned.max) * 0.5

        let stage = USDStage()
        stage.upAxis = USDToken("Y")
        stage.metersPerUnit = 1
        let piece = stage.definePrim(at: USDLayer.Path("/Piece"), type: USDToken("Xform"))
        stage.defaultPrim = piece
        // The turned model's extent, and the scale along each axis that makes it `size`.
        var fit = SIMD3<Double>(1, 1, 1)
        if let size {
            fit = Self.fit(turned: turned, height: measured.max.y - measured.min.y, to: size)
            // Measured against the model's own proportions, the unscaled source turned: the uniform part of the fit
            // (units, or a model made a little large) is free, and only the stretch of one axis against another is
            // bounded (decision 454).
            if let stretch = Self.stretch(of: fit) { throw .distorted(stretch) }
        }
        // Applied right to left: Z up to Y up, units to meters, the turn, the fit to `size`, then the move.
        let turning: USDPrim
        if size != nil {
            piece.addTransformOperation(type: .translate)
            piece.addTransformOperation(type: .scale)
            piece.attribute(named: USDToken("xformOp:translate"))
                .setValue(USDValue.Vec3d(-center.x * fit.x, -measured.min.y * fit.y, -center.z * fit.z))
            piece.attribute(named: USDToken("xformOp:scale")).setValue(USDValue.Vec3d(fit.x, fit.y, fit.z))
            turning = stage.definePrim(at: USDLayer.Path("/Piece/Turned"), type: USDToken("Xform"))
        } else {
            piece.addTransformOperation(type: .translate)
            turning = piece
        }
        turning.addTransformOperation(type: .rotateY)
        turning.addTransformOperation(type: .scale)
        if size == nil {
            piece.attribute(named: USDToken("xformOp:translate"))
                .setValue(USDValue.Vec3d(-center.x, -measured.min.y, -center.z))
        }
        turning.attribute(named: USDToken("xformOp:rotateY")).setValue(Angle.normalized(yawDegrees))
        turning.attribute(named: USDToken("xformOp:scale"))
            .setValue(USDValue.Vec3d(metersPerUnit, metersPerUnit, metersPerUnit))
        if measured.zUp {
            turning.addTransformOperation(type: .rotateX)
            turning.attribute(named: USDToken("xformOp:rotateX")).setValue(-90.0)
        }
        let assetPath = size == nil ? "/Piece/Asset" : "/Piece/Turned/Asset"
        let asset = stage.definePrim(at: USDLayer.Path(assetPath), type: USDToken("Xform"))
        do {
            try asset.references.add(USDPrim.Reference(assetPath: source.path, primPath: measured.root))
        } catch {
            throw .writeFailed(url.path, "the model could not be referenced (\(error))")
        }

        let folder = url.deletingLastPathComponent()
        let temporary = folder.appendingPathComponent(
            ".\(url.deletingPathExtension().lastPathComponent)-\(UUID().uuidString).usdz")
        do {
            try stage.exportPackage(to: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            let text = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            throw .writeFailed(url.path, text.replacingOccurrences(of: temporary.path, with: url.path))
        }
        guard rename(temporary.path, url.path) == 0 else {
            let reason = String(cString: strerror(errno))
            try? FileManager.default.removeItem(at: temporary)
            throw .writeFailed(url.path, reason)
        }
        do throws(PieceModelError) {
            return try PieceModelCheck.measurement(modelAt: url)
        } catch {
            throw .model(error)
        }
    }
}

/// Why a model could not be normalized.
public enum PieceModelNormalizeError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The source could not be measured, or is not used (decision 315).
    case model(PieceModelError)
    case writeFailed(String, String)
    /// Scaling to the size would stretch the model's proportions past `PieceModelNormalizer.maximumStretch` on an
    /// axis (decision 454).
    case distorted(PieceModelNormalizer.Stretch)

    public var description: String {
        switch self {
        case .model(let error): error.description
        case .writeFailed(let path, let reason): "Could not write \(path): \(reason)"
        case .distorted(let stretch):
            "The size is far from the model's own proportions: fitting it would make the model "
                + stretch.words + " as it was made. Check the width, depth and height, and the front's turn."
        }
    }
}

extension PieceModelNormalizer {
    /// How much more one axis may be scaled than another: the largest axis scale over the smallest, at most 2
    /// (decision 454, as the re-review's R2 corrected it).
    public static let maximumStretch = 2.0

    /// The per-axis scales of a fit that one axis stretches past `maximumStretch` against another.
    public struct Stretch: Sendable, Equatable {
        /// Width, height and depth: each axis's scale.
        public var width: Double
        public var height: Double
        public var depth: Double

        /// The largest scale over the smallest.
        public var ratio: Double { max(width, height, depth) / min(width, height, depth) }

        /// "2.4× as deep against its height", from the axes scaled most and least.
        public var words: String {
            let axes = [(width, "wide", "width"), (height, "tall", "height"), (depth, "deep", "depth")]
            let most = axes.max { $0.0 < $1.0 }!
            let least = axes.min { $0.0 < $1.0 }!
            return "\(ratio.formatted(.number.precision(.fractionLength(1))))× as \(most.1) against its \(least.2)"
        }
    }

    /// The stretch of fitting a model measuring `model` at its turn to `size`, as saving a listing's piece would write
    /// it (decision 454); `nil` within the bound. The piece sheet asks before saving, so a piece is never saved linked
    /// to a model its size refuses (decision 835).
    public static func stretch(from model: ItemSize, to size: ItemSize) -> Stretch? {
        var fit = SIMD3<Double>(1, 1, 1)
        let extent = SIMD3(model.width, model.height, model.depth)
        let wanted = SIMD3(size.width, size.height, size.depth)
        for axis in 0..<3 where extent[axis] > 1e-9 && wanted[axis] > 0 { fit[axis] = wanted[axis] / extent[axis] }
        return stretch(of: fit)
    }

    /// The stretch of `fit` (x, y, z scales) when its largest axis scale is more than `maximumStretch` times its
    /// smallest; `nil` within the bound, so a uniform scale, whatever its size, always passes.
    static func stretch(of fit: SIMD3<Double>) -> Stretch? {
        let smallest = fit.min()
        guard smallest > 0, smallest.isFinite, fit.max().isFinite else { return nil }
        guard fit.max() / smallest > maximumStretch + 1e-9 else { return nil }
        return Stretch(width: fit.x, height: fit.y, depth: fit.z)
    }
}
