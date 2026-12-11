import Foundation
import USDKit

/// Gives a model's root layer what everything downstream reads it through (decision 595): a `defaultPrim` that holds
/// the whole model, and an authored `metersPerUnit` and `upAxis`. A product page's model may have none of them, as one
/// whose root prims are a `Materials` prim and a separate prim of meshes bound to those materials: referencing the meshes'
/// prim alone would leave the bindings pointing outside the reference, so the materials would not resolve.
public enum ModelRoot {
    /// The prim every root prim is moved under when a layer with several root prims has no `defaultPrim`: `Model`, or
    /// `Model_1`, `Model_2` and on when a root prim already has that name.
    public static let wrapperName = "Model"

    /// What `settle(layerAt:)` changed.
    public struct Changes: Sendable, Equatable {
        /// The root prims moved under the new default prim, in their order; empty when none were moved.
        public var movedRoots: [String] = []
        /// The default prim set, when the layer had none.
        public var defaultPrim: String?
        /// The `metersPerUnit` written, when the layer did not author one: USD's fallback, 0.01 (centimeters).
        public var metersPerUnit: Double?
        /// The `upAxis` written, when the layer did not author one: USD's fallback, Y.
        public var upAxis: String?
        /// The prims given `MaterialBindingAPI` because they bind a material without it, by their final paths.
        public var bindingAPIApplied: [String] = []
        /// Each shading input rewritten so Apple's check passes, as `<attribute path>: <what changed>`.
        public var shadingRewritten: [String] = []

        public var isEmpty: Bool {
            movedRoots.isEmpty && defaultPrim == nil && metersPerUnit == nil && upAxis == nil
                && bindingAPIApplied.isEmpty && shadingRewritten.isEmpty
        }
    }

    /// Settles the root layer at `url` in place, as a page's model is prepared. A layer with no `defaultPrim` and one
    /// root prim gets that prim as its default. A layer with no `defaultPrim` and several root prims has them all moved,
    /// in order, under a new `Xform` (`wrapperName`), which becomes the default prim, and every relationship target and
    /// attribute connection that named a moved prim is rewritten to its new path, so a mesh's `material:binding` to a
    /// material in another root prim still resolves. A missing `metersPerUnit` or `upAxis` is written as the value USD
    /// itself reads for a layer without one (`UsdGeomGetStageMetersPerUnit` falls back to 0.01, centimeters, and the
    /// up axis to Y), so the prepared model says what it is read as. A prim that binds a material without
    /// `MaterialBindingAPI` is given it, as Apple's check requires and USD's own fix for that finding does, and the
    /// shading inputs the check refuses are rewritten where wrong (`rewriteShading`). Internal references, inherits and specializes that
    /// name a moved prim are not rewritten; a model that uses them keeps its first root prim's reading.
    @discardableResult
    public static func settle(layerAt url: URL) throws -> Changes {
        let layer = try USDLayer.open(url.path)
        let stage = try USDStage.open(rootLayer: layer)
        var changes = Changes()
        let authored = Set(layer.fields(at: .absoluteRoot).map(\.description))
        if !authored.contains("metersPerUnit") {
            let fallback = stage.metersPerUnit
            stage.metersPerUnit = fallback
            changes.metersPerUnit = fallback
        }
        if !authored.contains("upAxis") {
            let fallback = stage.upAxis
            stage.upAxis = fallback
            changes.upAxis = fallback.description
        }
        if layer.defaultPrim == nil {
            let roots = layer.prim(at: .absoluteRoot)?.children ?? []
            if roots.count == 1 {
                layer.defaultPrim = roots[0].name
                changes.defaultPrim = roots[0].name.description
            } else if roots.count > 1 {
                let names = Set(roots.map(\.name.description))
                var name = wrapperName
                var suffix = 0
                while names.contains(name) {
                    suffix += 1
                    name = "\(wrapperName)_\(suffix)"
                }
                let wrapper = USDLayer.Path("/\(name)")
                stage.definePrim(at: wrapper, type: USDToken("Xform"))
                let moved = roots.map(\.path)
                for old in moved {
                    guard layer.copy(from: old, to: wrapper.appending(child: old.name)) else {
                        throw SettleError.copyFailed(old.description)
                    }
                }
                for old in moved { _ = stage.removePrim(at: old) }
                retarget(in: layer, stage: stage, from: moved, under: wrapper)
                layer.defaultPrim = USDToken(name)
                changes.defaultPrim = name
                changes.movedRoots = moved.map(\.description)
            }
        }
        for prim in stage.allDescendants where !prim.hasAPISchema(USDToken("MaterialBindingAPI")) {
            let binds = prim.properties.contains { $0.name.description.hasPrefix("material:binding") }
            guard binds else { continue }
            try prim.applyAPISchema(USDToken("MaterialBindingAPI"))
            changes.bindingAPIApplied.append(prim.path.description)
        }
        changes.shadingRewritten = rewriteShading(in: layer, stage: stage)
        if !changes.isEmpty { try layer.save() }
        return changes
    }

    /// The 8-bit normal map's scale and bias, which read a texel in [0, 1] as a direction in [-1, 1].
    static let normalScale = USDValue.Vec4f(2, 2, 2, 1)
    static let normalBias = USDValue.Vec4f(-1, -1, -1, 0)

    /// Rewrites the shading inputs `usdchecker --arkit` refuses and that have one meaning (decision 595), and only
    /// where they are wrong: a `UsdPreviewSurface`'s `inputs:diffuseColor` typed `float3` is retyped `color3f`; a
    /// `UsdPrimvarReader`'s `inputs:varname` typed `token` is retyped `string`, its value kept; and a `UsdUVTexture`
    /// connected to a surface's `inputs:normal` is given `inputs:sourceColorSpace` `raw`, `inputs:scale` (2, 2, 2, 1)
    /// and `inputs:bias` (-1, -1, -1, 0), each only when not authored.
    private static func rewriteShading(in layer: USDLayer, stage: USDStage) -> [String] {
        var rewritten: [String] = []
        let shaders = stage.allDescendants.filter { $0.isSchema(USDToken("Shader")) }
        func identifier(of prim: USDPrim) -> String {
            let id: USDToken? = prim.attribute(named: USDToken("info:id")).value()
            return id?.description ?? ""
        }
        func retype(_ attribute: USDPrim.Attribute, to type: String) -> Bool {
            guard let spec = layer.spec(at: attribute.path) else { return false }
            return spec.setField(USDToken("typeName"), to: USDToken(type))
        }
        for shader in shaders {
            let id = identifier(of: shader)
            if id == "UsdPreviewSurface" {
                let diffuse = shader.attribute(named: USDToken("inputs:diffuseColor"))
                if diffuse.isValid && diffuse.typeName == .float3 && retype(diffuse, to: "color3f") {
                    rewritten.append("\(diffuse.path.description): float3 to color3f")
                }
                for source in shader.attribute(named: USDToken("inputs:normal")).connections {
                    let texture = stage.prim(at: source.primPath)
                    guard texture.isValid, identifier(of: texture) == "UsdUVTexture" else { continue }
                    let space = texture.path.appending(property: USDToken("inputs:sourceColorSpace"))
                    if layer.spec(at: space) == nil {
                        texture.makeAttribute(named: USDToken("inputs:sourceColorSpace"), as: .token, custom: false)
                            .setValue(USDToken("raw"))
                        rewritten.append("\(texture.path.description).inputs:sourceColorSpace: raw")
                    }
                    for (name, value) in [("inputs:scale", normalScale), ("inputs:bias", normalBias)] {
                        guard layer.spec(at: texture.path.appending(property: USDToken(name))) == nil else { continue }
                        texture.makeAttribute(named: USDToken(name), as: .float4, custom: false).setValue(value)
                        rewritten.append("\(texture.path.description).\(name): 8-bit normal map")
                    }
                }
            } else if id.hasPrefix("UsdPrimvarReader") {
                let varname = shader.attribute(named: USDToken("inputs:varname"))
                guard varname.isValid, varname.typeName == .token else { continue }
                let value: USDToken? = varname.value()
                guard let spec = layer.spec(at: varname.path), retype(varname, to: "string") else { continue }
                if let value { spec.setField(USDToken("default"), to: value.description) }
                rewritten.append("\(varname.path.description): token to string")
            }
        }
        return rewritten
    }

    /// Why a layer could not be settled.
    public enum SettleError: Error, CustomStringConvertible {
        case copyFailed(String)

        public var description: String {
            switch self {
            case .copyFailed(let path): "\(path) could not be moved under the model's default prim"
            }
        }
    }

    /// `path` moved under `wrapper` when it lies in one of `moved`, else `nil`.
    static func moved(_ path: USDLayer.Path, from moved: [USDLayer.Path], under wrapper: USDLayer.Path)
        -> USDLayer.Path?
    {
        guard moved.contains(where: { path.hasPrefix($0) }) else { return nil }
        return USDLayer.Path(wrapper.description + path.description)
    }

    /// Rewrites every relationship target and attribute connection in `layer` that names a prim under one of `moved`.
    private static func retarget(
        in layer: USDLayer, stage: USDStage, from roots: [USDLayer.Path], under wrapper: USDLayer.Path
    ) {
        var specs = layer.prim(at: .absoluteRoot)?.children ?? []
        while let spec = specs.popLast() {
            specs += spec.children
            for relationship in spec.relationships {
                for target in relationship.targetPaths ?? [] {
                    if let new = moved(target, from: roots, under: wrapper) {
                        relationship.replaceTarget(target, with: new)
                    }
                }
            }
            for attribute in spec.attributes {
                let connections = attribute.connectionPaths ?? []
                let mapped = connections.map { moved($0, from: roots, under: wrapper) ?? $0 }
                guard mapped != connections else { continue }
                stage.attribute(at: spec.path.appending(property: attribute.name)).connections = mapped
            }
        }
    }
}
