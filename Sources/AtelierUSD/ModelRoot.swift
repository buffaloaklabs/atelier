import Foundation
import USDKit

/// Gives a model's root layer what everything downstream reads it through (decision 595): a `defaultPrim` that holds
/// the whole model, and an authored `metersPerUnit` and `upAxis`. A product page's model may have none of them, as one
/// whose root prims are a `Materials` prim and a separate prim of meshes bound to those materials: referencing the meshes'
/// prim alone would leave the bindings pointing outside the reference, so the materials would not resolve.
public enum ModelRoot {
    /// The prim the geometry and the root prims it needs are moved under when a layer has no `defaultPrim`: `Model`, or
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
        /// What was left as it was, and why, as sentences.
        public var notes: [String] = []

        public var isEmpty: Bool {
            movedRoots.isEmpty && defaultPrim == nil && metersPerUnit == nil && upAxis == nil
                && bindingAPIApplied.isEmpty && shadingRewritten.isEmpty
        }
    }

    /// Settles the root layer at `url` in place, as a page's model is prepared. A missing `metersPerUnit` or `upAxis`
    /// is written as the value USD itself reads for a layer without one (`UsdGeomGetStageMetersPerUnit` falls back to
    /// 0.01, centimeters, and the up axis to Y), so the prepared model says what it is read as.
    ///
    /// A layer with no `defaultPrim` is given one that holds the model's geometry and what it needs (decision 595). The
    /// geometry is the first root prim with a mesh under it, the prim `PieceModelCheck` reads without a default; with it
    /// go the root prims its relationship targets and attribute connections reach, followed on from those, such as a
    /// separate `Materials` prim its meshes are bound to. Every other root prim, another mesh root such as a shadow
    /// plane included, stays where it is, outside the default prim, so what is measured is what was measured before.
    /// When the geometry needs nothing outside itself it becomes the default prim as it is. Otherwise those root prims
    /// are moved, in order, under a new `Xform` (`wrapperName`), which becomes the default prim, and every relationship
    /// target and attribute connection in the layer that named a moved prim is rewritten, in every list operation
    /// (explicit, prepended, appended and deleted) and inside variants, so a mesh's `material:binding` still resolves.
    /// A layer with no mesh and one root prim gets that prim as its default. Nothing is moved, and a note says why, when
    /// an inherit, a specialize or an internal reference or payload anywhere in the layer crosses from one root prim to
    /// another, since moving one end would break the arc; the model is then read through its first mesh root as before.
    ///
    /// A prim that binds a material without `MaterialBindingAPI` is given it, as Apple's check requires and USD's own
    /// fix for that finding does, and the shading inputs the check refuses are rewritten where wrong (`rewriteShading`).
    @discardableResult
    public static func settle(layerAt url: URL) throws -> Changes {
        USDWork.begin()
        defer { USDWork.end() }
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
            try giveDefaultPrim(layer: layer, stage: stage, changes: &changes)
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

    /// The fields that hold paths to prims or properties a move must follow.
    static let pathFields = ["targetPaths", "connectionPaths"]

    private static func giveDefaultPrim(layer: USDLayer, stage: USDStage, changes: inout Changes) throws {
        let roots = (layer.prim(at: .absoluteRoot)?.children ?? []).map(\.path)
        guard !roots.isEmpty else { return }
        let meshes = stage.allDescendants.filter { $0.isSchema(USDToken("Mesh")) }.map(\.path)
        guard let geometry = roots.first(where: { root in meshes.contains { $0.hasPrefix(root) } }) else {
            if roots.count == 1 {
                layer.defaultPrim = roots[0].name
                changes.defaultPrim = roots[0].name.description
            }
            return
        }
        let specs = primSpecs(in: layer)
        if let crossing = crossingArc(in: specs, roots: roots) {
            changes.notes.append(
                "The model's root prims were left as they are: \(crossing) crosses from one root prim to another.")
            return
        }
        // The geometry, and the root prims its paths reach, followed on.
        var needed = [geometry]
        var queue = [geometry]
        while let root = queue.popLast() {
            for spec in specs where spec.path.hasPrefix(root) {
                for path in paths(in: spec, layer: layer) {
                    guard let reached = roots.first(where: { path.hasPrefix($0) }), !needed.contains(reached) else {
                        continue
                    }
                    needed.append(reached)
                    queue.append(reached)
                }
            }
        }
        if needed == [geometry] {
            layer.defaultPrim = geometry.name
            changes.defaultPrim = geometry.name.description
            return
        }
        let moved = roots.filter { needed.contains($0) }
        let names = Set(roots.map(\.name.description))
        var name = wrapperName
        var suffix = 0
        while names.contains(name) {
            suffix += 1
            name = "\(wrapperName)_\(suffix)"
        }
        let wrapper = USDLayer.Path("/\(name)")
        stage.definePrim(at: wrapper, type: USDToken("Xform"))
        for old in moved {
            guard layer.copy(from: old, to: wrapper.appending(child: old.name)) else {
                throw SettleError.copyFailed(old.description)
            }
        }
        for old in moved { _ = stage.removePrim(at: old) }
        try retarget(in: layer, from: moved, under: wrapper)
        layer.defaultPrim = USDToken(name)
        changes.defaultPrim = name
        changes.movedRoots = moved.map(\.description)
    }

    /// Every prim spec in `layer`, variants' included.
    static func primSpecs(in layer: USDLayer) -> [USDPrim.Spec] {
        var found: [USDPrim.Spec] = []
        var specs = layer.prim(at: .absoluteRoot)?.children ?? []
        while let spec = specs.popLast() {
            found.append(spec)
            specs += spec.children
            for set in spec.variantSetNames {
                for variant in spec.variantNames(in: set) {
                    if let inner = layer.prim(at: spec.path.appending(variantSet: set, variant: variant)) {
                        specs.append(inner)
                    }
                }
            }
        }
        return found
    }

    /// The root prim a path lies under, its variant selections taken out.
    static func root(of path: USDLayer.Path, in roots: [USDLayer.Path]) -> USDLayer.Path? {
        let plain = path.strippingAllVariantSelections()
        return roots.first { plain.hasPrefix($0) }
    }

    /// A list operation's items, in every operation.
    static func allItems<T>(_ list: USDLayer.ListOperation<T>) -> [T] {
        [.explicit, .prepended, .appended, .deleted].flatMap { list.items(for: $0) }
    }

    /// The first inherit, specialize or internal reference or payload that leads from one root prim to another, in
    /// words, else `nil`.
    static func crossingArc(in specs: [USDPrim.Spec], roots: [USDLayer.Path]) -> String? {
        for spec in specs {
            guard let from = root(of: spec.path, in: roots) else { continue }
            var targets: [(String, USDLayer.Path)] = []
            for field in ["inheritPaths", "specializes"] {
                if let list = spec.field(USDToken(field), as: USDLayer.ListOperation<USDLayer.Path>.self) {
                    targets += allItems(list).map { (field == "specializes" ? "a specialize" : "an inherit", $0) }
                }
            }
            if let list = spec.field(USDToken("references"), as: USDLayer.ListOperation<USDPrim.Reference>.self) {
                for reference in allItems(list) where (reference.assetPath ?? "").isEmpty {
                    if let path = reference.primPath { targets.append(("an internal reference", path)) }
                }
            }
            if let list = spec.field(USDToken("payload"), as: USDLayer.ListOperation<USDPrim.Payload>.self) {
                for payload in allItems(list) where (payload.assetPath ?? "").isEmpty {
                    if let path = payload.primPath { targets.append(("an internal payload", path)) }
                }
            }
            for (kind, target) in targets {
                let absolute =
                    target.isAbsolute ? target : target.absolute(at: spec.path.strippingAllVariantSelections())
                if let to = root(of: absolute, in: roots), to != from {
                    return "\(kind) from \(spec.path.description) to \(absolute.description)"
                }
            }
        }
        return nil
    }

    /// Every target and connection path `spec`'s properties name, made absolute.
    static func paths(in spec: USDPrim.Spec, layer: USDLayer) -> [USDLayer.Path] {
        let anchor = spec.path.strippingAllVariantSelections()
        var found: [USDLayer.Path] = []
        for property in spec.properties {
            guard let propertySpec = layer.spec(at: spec.path.appending(property: property.name)) else { continue }
            for field in pathFields {
                guard let list = propertySpec.field(USDToken(field), as: USDLayer.ListOperation<USDLayer.Path>.self)
                else { continue }
                found += allItems(list).map { $0.isAbsolute ? $0 : $0.absolute(at: anchor) }
            }
        }
        return found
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

    /// Rewrites every relationship target and attribute connection in `layer`, variants' included and in every list
    /// operation, that names a prim under one of `roots`.
    private static func retarget(in layer: USDLayer, from roots: [USDLayer.Path], under wrapper: USDLayer.Path) throws {
        for spec in primSpecs(in: layer) {
            let anchor = spec.path.strippingAllVariantSelections()
            for property in spec.properties {
                guard let propertySpec = layer.spec(at: spec.path.appending(property: property.name)) else {
                    continue
                }
                for field in pathFields {
                    guard
                        var list = propertySpec.field(
                            USDToken(field), as: USDLayer.ListOperation<USDLayer.Path>.self)
                    else { continue }
                    var changed = false
                    for operation in [USDLayer.ListOperationType.explicit, .prepended, .appended, .deleted] {
                        let items = list.items(for: operation)
                        let mapped = items.map { item in
                            let absolute = item.isAbsolute ? item : item.absolute(at: anchor)
                            return moved(absolute, from: roots, under: wrapper) ?? item
                        }
                        guard mapped != items else { continue }
                        try list.setItems(mapped, for: operation)
                        changed = true
                    }
                    if changed { propertySpec.setField(USDToken(field), to: list) }
                }
            }
        }
    }
}
