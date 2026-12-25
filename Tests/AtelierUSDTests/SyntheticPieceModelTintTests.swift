#if os(macOS)
    import Foundation
    import Testing
    import USDKit

    @testable import AtelierUSD

    /// The made-up tint a script's stand-in finisher paints (decision 547): only the parts named change color.
    @Suite(.usesUSD)
    struct SyntheticPieceModelTintTests {
        private static func colors(_ url: URL, in folder: URL) throws -> [SIMD3<Double>] {
            let root = try ModelConverter.extract(url, into: folder.appending(path: UUID().uuidString))
            let stage = try USDStage.open(root)
            return stage.allDescendants.compactMap { prim in
                guard prim.hasAttribute(named: USDToken("inputs:diffuseColor")),
                    let color: USDValue.Vec3f = prim.attribute(named: USDToken("inputs:diffuseColor")).value()
                else { return nil }
                return SIMD3(Double(color.x), Double(color.y), Double(color.z))
            }
        }

        private static func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool {
            abs(a.x - b.x) < 0.01 && abs(a.y - b.y) < 0.01 && abs(a.z - b.z) < 0.01
        }

        @Test func onlyThePartsNamedAreTinted() throws {
            let folder = try temporaryDirectory()
            let chair = folder.appending(path: "chair.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: chair)
            let legs = folder.appending(path: "legs.usdz")
            try SyntheticPieceModel.tint(modelAt: chair, fabric: false, wood: true, to: legs)
            let colors = try Self.colors(legs, in: folder)
            #expect(colors.contains { Self.near($0, SyntheticPieceModel.tintedWood) })
            #expect(!colors.contains { Self.near($0, SyntheticPieceModel.chairWood) })
            #expect(colors.contains { Self.near($0, SyntheticPieceModel.chairFabric) })
            #expect(try Self.colors(chair, in: folder).contains { Self.near($0, SyntheticPieceModel.chairWood) })
        }
    }
#endif
