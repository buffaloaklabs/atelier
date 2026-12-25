#if os(macOS)
    import AtelierCore
    import Foundation
    import USDKit

    extension SyntheticPieceModel {
        /// A made-up model with its chair colors painted the made-up tints, for a script's stand-in finisher (decision
        /// 547): each material whose color is the chair's fabric (with `fabric`) or wood (with `wood`) takes its flat
        /// tint, written to `target` through Apple's tools. Not a finish: a screenshot's stand-in for one.
        public static func tint(modelAt source: URL, fabric: Bool, wood: Bool, to target: URL) throws {
            let folder = target.deletingLastPathComponent()
                .appending(path: ".tint-\(UUID().uuidString)", directoryHint: .isDirectory)
            defer { try? FileManager.default.removeItem(at: folder) }
            let root = try ModelConverter.extract(source, into: folder)
            try USDWork.exclusively { () throws in
                let stage = try USDStage.open(root)
                func near(_ color: USDValue.Vec3f, _ reference: SIMD3<Double>) -> Bool {
                    abs(Double(color.x) - reference.x) < 0.01 && abs(Double(color.y) - reference.y) < 0.01
                        && abs(Double(color.z) - reference.z) < 0.01
                }
                for prim in stage.allDescendants where prim.hasAttribute(named: USDToken("inputs:diffuseColor")) {
                    let attribute = prim.attribute(named: USDToken("inputs:diffuseColor"))
                    guard let color: USDValue.Vec3f = attribute.value() else { continue }
                    let tint: SIMD3<Double>? =
                        fabric && near(color, chairFabric)
                        ? tintedFabric : wood && near(color, chairWood) ? tintedWood : nil
                    if let tint { attribute.setValue(USDValue.Vec3f(Float(tint.x), Float(tint.y), Float(tint.z))) }
                }
                try stage.save()
            }
            try? FileManager.default.removeItem(at: target)
            try ModelConverter.package(root: root, to: target)
        }
    }
#endif
