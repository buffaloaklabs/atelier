#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing
    import simd

    @testable import AtelierUSD

    /// The bake (decision 546) over flat made-up quads and textures drawn in the test.
    struct FinishBakeTests {
        /// A flat 1 m square facing up in the x–z plane, a grid of 16 by 16 quads, its coordinates spanning most of
        /// the atlas: one chart, or with `split` two halves (x below and above 0.5) in charts far apart.
        static func floor(side: Int, split: Bool = false) -> FinishMesh {
            var points: [SIMD3<Float>] = []
            var uvs: [SIMD2<Float>] = []
            var triangles: [SIMD3<Int32>] = []
            let charts: [(x: ClosedRange<Float>, u: ClosedRange<Float>)] =
                split ? [(0...0.5, 0.02...0.38), (0.5...1, 0.62...0.98)] : [(0...1, 0.02...0.98)]
            for chart in charts {
                let columns = split ? 8 : 16
                let base = Int32(points.count)
                for j in 0...16 {
                    for i in 0...columns {
                        let (fx, fz) = (Float(i) / Float(columns), Float(j) / 16)
                        let x = chart.x.lowerBound + (chart.x.upperBound - chart.x.lowerBound) * fx
                        points.append(SIMD3(x, 0, -fz))
                    }
                }
                func uv(_ i: Int, _ j: Int) -> SIMD2<Float> {
                    let (fx, fz) = (Float(i) / Float(columns), Float(j) / 16)
                    return SIMD2(
                        chart.u.lowerBound + (chart.u.upperBound - chart.u.lowerBound) * fx, 0.02 + 0.96 * fz)
                }
                for j in 0..<16 {
                    for i in 0..<columns {
                        let a = base + Int32(j * (columns + 1) + i)
                        let (b, c, d) = (a + 1, a + 1 + Int32(columns + 1), a + Int32(columns + 1))
                        triangles += [SIMD3(a, b, c), SIMD3(a, c, d)]
                        uvs += [uv(i, j), uv(i + 1, j), uv(i + 1, j + 1), uv(i, j), uv(i + 1, j + 1), uv(i, j + 1)]
                    }
                }
            }
            return FinishMesh(points: points, cornerUVs: uvs, triangles: triangles)
        }

        /// A texture drawn by `color(x, y)` (each channel 0…1, sRGB).
        static func texture(side: Int, _ color: (Int, Int) -> SIMD3<Float>) -> FinishTexture {
            var rgba = [UInt8](repeating: 255, count: side * side * 4)
            for y in 0..<side {
                for x in 0..<side {
                    let c = color(x, y)
                    let i = (y * side + x) * 4
                    rgba[i] = UInt8((min(1, max(0, c.x)) * 255).rounded())
                    rgba[i + 1] = UInt8((min(1, max(0, c.y)) * 255).rounded())
                    rgba[i + 2] = UInt8((min(1, max(0, c.z)) * 255).rounded())
                }
            }
            return FinishTexture(width: side, height: side, rgba: rgba)
        }

        static func lab(_ rgba: [UInt8], _ i: Int) -> SIMD3<Float> {
            FinishColor.lab(
                SIMD3(
                    FinishColor.toLinear(Float(rgba[i * 4]) / 255), FinishColor.toLinear(Float(rgba[i * 4 + 1]) / 255),
                    FinishColor.toLinear(Float(rgba[i * 4 + 2]) / 255)))
        }

        static func correlation(_ a: [Float], _ b: [Float]) -> Float {
            let (ma, mb) = (a.reduce(0, +) / Float(a.count), b.reduce(0, +) / Float(b.count))
            var (sab, saa, sbb): (Float, Float, Float) = (0, 0, 0)
            for (x, y) in zip(a, b) {
                sab += (x - ma) * (y - mb)
                saa += (x - ma) * (x - ma)
                sbb += (y - mb) * (y - mb)
            }
            return sab / max(1e-9, (saa * sbb).squareRoot())
        }

        /// A swatch of vertical stripes, one dark and one light, `pixels` wide each.
        static func stripes(meters: Double) -> FabricSwatch {
            let side = 64
            let linear = (0..<(side * side)).map { i -> SIMD3<Float> in
                (i % side) < side / 2 ? SIMD3(repeating: 0.05) : SIMD3(repeating: 0.6)
            }
            return FabricSwatch(side: side, linear: linear, meters: meters)
        }

        /// A large triangle's margin reaches under a texel past its edges, however large it is.
        @Test func aTrianglesMarginIsMeasuredInTexels() {
            var drawn: [(Int, Int)] = []
            FinishBake.raster(
                (SIMD2(10, 10), SIMD2(210, 10), SIMD2(10, 210)), width: 256, height: 256,
                margin: FinishBake.rasterMargin
            ) { drawn.append(($0, $1)) }
            let reach = FinishBake.rasterMargin + 0.01
            for (x, y) in drawn {
                let (cx, cy) = (Float(x) + 0.5, Float(y) + 0.5)
                #expect(cx >= 10 - reach && cy >= 10 - reach)
                #expect((cx + cy - 220) / Float(2).squareRoot() <= reach)
            }
            #expect(drawn.contains { $0 == (9, 50) } && !drawn.contains { $0 == (8, 50) })
        }

        /// On a repeating texture, coordinates a whole image away read and write the same texels (decision 549).
        @Test func repeatingCoordinatesWrap() {
            let side = 64
            let mesh = Self.floor(side: side)
            let shifted = FinishMesh(
                points: mesh.points, cornerUVs: mesh.cornerUVs.map { $0 + SIMD2(1, -2) }, triangles: mesh.triangles)
            let parts = [AppliedFinish.Part?](repeating: .legs, count: mesh.triangles.count)
            let source = Self.texture(side: side) { x, _ in SIMD3(repeating: 0.2 + 0.4 * Float(x) / Float(side)) }
            let walnut = LabColor(l: 30, a: 10, b: 18)
            let plain = FinishBake.bake(source, mesh: mesh, parts: parts, upholstery: nil, legs: walnut)
            let moved = FinishBake.bake(source, mesh: shifted, parts: parts, upholstery: nil, legs: walnut)
            #expect(plain.applied == [.legs] && moved.applied == [.legs])
            #expect(plain.rgba == moved.rgba)
        }

        /// A part none of whose texels could be written is not reported baked (decision 549).
        @Test func aPartWithNoTexelsWrittenIsNotApplied() {
            let side = 64
            let mesh = Self.floor(side: side)
            let collapsed = FinishMesh(
                points: mesh.points, cornerUVs: mesh.cornerUVs.map { _ in SIMD2(0.5, 0.5) },
                triangles: mesh.triangles)
            let parts = [AppliedFinish.Part?](repeating: .legs, count: mesh.triangles.count)
            let source = Self.texture(side: side) { _, _ in SIMD3(repeating: 0.4) }
            let baked = FinishBake.bake(
                source, mesh: collapsed, parts: parts, upholstery: nil, legs: LabColor(l: 30, a: 10, b: 18))
            #expect(baked.applied.isEmpty && baked.rgba == source.rgba)
        }

        /// A texture over the bake's largest side is box-filtered down by a whole factor (decision 550).
        @Test func aLargeTextureIsDownsampled() {
            let (width, height) = (10, 6)
            let rgba = (0..<(width * height)).flatMap { i -> [UInt8] in
                let x = i % width
                return [UInt8(x * 20), 50, x < 5 ? 0 : 200, 255]
            }
            let small = FinishTexture.downsampled((width, height, rgba), maximumSide: 4)
            #expect(small.factor == 3 && small.width == 3 && small.height == 2)
            #expect(Array(small.rgba[0..<4]) == [20, 50, 0, 255])
            let same = FinishTexture.downsampled((width, height, rgba), maximumSide: 10)
            #expect(same.factor == 1 && same.rgba == rgba)
        }

        /// A canceled bake writes nothing (decision 551).
        @Test func aCanceledBakeWritesNothing() {
            let built = SyntheticFinishModel.build(.leggedStool(.init()))
            let split = FinishSplit.split(built.mesh, texture: built.texture)
            let cancellation = FinishCancellation()
            cancellation.cancel()
            let baked = FinishBake.bake(
                built.texture, mesh: built.mesh, parts: split.parts, upholstery: nil,
                legs: LabColor(l: 30, a: 10, b: 18), parallel: true, cancellation: cancellation)
            #expect(baked.applied.isEmpty && baked.rgba == built.texture.rgba)
        }

        /// A model made at 1 m and placed at 2.4 m gets the weave of one made at 2.4 m (decision 552).
        @Test func aScaledModelIsBakedAtItsRealSize() {
            let side = 256
            let unit = Self.floor(side: side)
            let large = FinishMesh(
                points: unit.points.map { $0 * 2.4 }, cornerUVs: unit.cornerUVs, triangles: unit.triangles)
            let parts = [AppliedFinish.Part?](repeating: .upholstery, count: unit.triangles.count)
            let plain = Self.texture(side: side) { _, _ in SIMD3(repeating: 0.6) }
            let stripes = Self.stripes(meters: 0.25)
            let authored = FinishBake.bake(plain, mesh: large, parts: parts, upholstery: stripes, legs: nil)
            let scaled = FinishBake.bake(
                plain, mesh: unit, parts: parts, upholstery: stripes, legs: nil,
                placement: FinishBake.Placement(yawDegrees: 0, scale: SIMD3(2.4, 2.4, 2.4)))
            let unscaled = FinishBake.bake(plain, mesh: unit, parts: parts, upholstery: stripes, legs: nil)
            let difference = zip(authored.rgba, scaled.rgba).map { abs(Int($0) - Int($1)) }.max() ?? 0
            #expect(difference <= 2)
            #expect(authored.rgba != unscaled.rgba)
        }

        /// The placement turns as `Vec2.rotated(byDegrees:)` does: +z toward +x.
        @Test func thePlacementTurnsAsThePlanDoes() {
            let turned = FinishBake.Placement(yawDegrees: 90, scale: SIMD3(2, 1, 1)).apply(SIMD3(0, 0, 1))
            #expect(abs(turned.x - 2) < 1e-5 && abs(turned.z) < 1e-5)
        }

        /// A point not a number or far away welds without trapping (decision 558).
        @Test func nonFinitePointsDoNotTrap() {
            #expect(FinishMesh.weldKey(.nan) == 0)
            #expect(FinishMesh.weldKey(.infinity) == .max && FinishMesh.weldKey(-1e30) < -2_000_000_000)
            let mesh = FinishMesh(
                points: [SIMD3(.nan, 0, 0), SIMD3(1e30, 0, 0), SIMD3(0, 0, 1)],
                cornerUVs: [.zero, SIMD2(1, 0), SIMD2(0, 1)], triangles: [SIMD3(0, 1, 2)])
            #expect(mesh.weldedCount == 3)
        }

        /// A transparent gutter texel keeps its color; an opaque one takes the fill (decision 559).
        @Test func aTransparentGutterKeepsItsColor() {
            var image: [FinishBake.Packed] = [
                FinishBake.Packed(0.5, 0.5, 0.5, 1), FinishBake.Packed(0.1, 0.2, 0.3, 0), FinishBake.Packed(0, 0, 0, 1),
                FinishBake.Packed(0.5, 0.5, 0.5, 1),
            ]
            var covered = [true, false, false, true]
            FinishBake.pullPush(&image, covered: &covered, width: 2, height: 2)
            #expect(image[1] == FinishBake.Packed(0.1, 0.2, 0.3, 0))
            #expect(image[2] == FinishBake.Packed(0.5, 0.5, 0.5, 1))
        }

        @Test func theSwatchTilesAtItsRealScale() {
            let side = 256
            let mesh = Self.floor(side: side)
            let parts = [AppliedFinish.Part?](repeating: .upholstery, count: mesh.triangles.count)
            let plain = Self.texture(side: side) { _, _ in SIMD3(repeating: 0.6) }
            let baked = FinishBake.bake(
                plain, mesh: mesh, parts: parts, upholstery: Self.stripes(meters: 0.25), legs: nil)
            #expect(baked.applied == [.upholstery])
            // Along a row across the 1 m square: four dark-to-light steps, one a stripe pair every 0.25 m.
            let row = side / 2
            let lightness = (0..<side).map { Self.lab(baked.rgba, row * side + $0).x }
            let inside = Array(lightness[Int(Float(side) * 0.03)..<Int(Float(side) * 0.97)])
            let mean = inside.reduce(0, +) / Float(inside.count)
            let rises = zip(inside, inside.dropFirst()).filter { $0 < mean && $1 >= mean }.count
            #expect(rises == 4)
        }

        @Test func theOldPatternGoesAndTheShadingStays() {
            let side = 256
            let mesh = Self.floor(side: side)
            let parts = [AppliedFinish.Part?](repeating: .upholstery, count: mesh.triangles.count)
            // A checkerboard of 16-pixel squares times a ramp from left to right.
            func checker(_ x: Int, _ y: Int) -> Float { ((x / 16) + (y / 16)) % 2 == 0 ? 1 : 0.55 }
            func ramp(_ x: Int) -> Float { 0.3 + 0.7 * Float(x) / Float(side) }
            let source = Self.texture(side: side) { x, y in SIMD3(repeating: checker(x, y) * ramp(x)) }
            let flat = FabricSwatch(side: 8, linear: .init(repeating: SIMD3(repeating: 0.4), count: 64), meters: 0.1)
            let baked = FinishBake.bake(source, mesh: mesh, parts: parts, upholstery: flat, legs: nil)
            let row = side / 2
            let xs = Array(Int(Float(side) * 0.1)..<Int(Float(side) * 0.9))
            let out = xs.map { Self.lab(baked.rgba, row * side + $0).x }
            #expect(abs(Self.correlation(out, xs.map { checker($0, row) })) < 0.1)
            #expect(Self.correlation(out, xs.map { ramp($0) }) > 0.9)
        }

        @Test func chartsDoNotShowAcrossASeam() {
            let side = 256
            let mesh = Self.floor(side: side, split: true)
            let parts = [AppliedFinish.Part?](repeating: .upholstery, count: mesh.triangles.count)
            // The two charts lit very differently in the atlas: the left one dark, the right one light.
            let source = Self.texture(side: side) { x, _ in SIMD3(repeating: x < side / 2 ? 0.3 : 0.7) }
            let flat = FabricSwatch(side: 8, linear: .init(repeating: SIMD3(repeating: 0.4), count: 64), meters: 0.1)
            let baked = FinishBake.bake(source, mesh: mesh, parts: parts, upholstery: flat, legs: nil)
            // The texels each side of the seam in 3D: the left chart's right edge, the right chart's left edge.
            let row = side / 2
            let left = Self.lab(baked.rgba, row * side + Int(0.38 * Float(side)) - 2).x
            let right = Self.lab(baked.rgba, row * side + Int(0.62 * Float(side)) + 2).x
            #expect(abs(left - right) / max(left, right) < 0.03)
        }

        @Test(arguments: ["5D402B", "C8AF8C"])
        func woodKeepsItsLightnessSpreadForLightAndDarkTargets(hex: String) throws {
            let side = 256
            let mesh = Self.floor(side: side)
            let parts = [AppliedFinish.Part?](repeating: .legs, count: mesh.triangles.count)
            // Grain: L 40 ± 8 in stripes along the rows.
            let grained = Self.texture(side: side) { x, y in
                let l = 40 + 8 * sin(Float(y) * 0.7 + Float(x) * 0.05)
                let lin = FinishColor.linear(lab: SIMD3(l, 8, 20))
                return SIMD3(FinishColor.toSRGB(lin.x), FinishColor.toSRGB(lin.y), FinishColor.toSRGB(lin.z))
            }
            let target = try #require(LabColor(srgbHex: hex))
            let baked = FinishBake.bake(grained, mesh: mesh, parts: parts, upholstery: nil, legs: target)
            let inside = (Int(Float(side) * 0.1)..<Int(Float(side) * 0.9)).flatMap { y in
                (Int(Float(side) * 0.1)..<Int(Float(side) * 0.9)).map { y * side + $0 }
            }
            func spread(_ values: [Float]) -> Float {
                let mean = values.reduce(0, +) / Float(values.count)
                return (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(values.count)).squareRoot()
            }
            let before = spread(inside.map { Self.lab(grained.rgba, $0).x })
            let after = inside.map { Self.lab(baked.rgba, $0) }
            #expect(spread(after.map(\.x)) >= 0.9 * before)
            let mean = after.reduce(SIMD3<Float>.zero, +) / Float(after.count)
            #expect(simd_length(mean - FinishColor.lab(target)) < 3)
        }

        @Test func bothWoodsKeepTheSameSpread() throws {
            let side = 128
            let mesh = Self.floor(side: side)
            let parts = [AppliedFinish.Part?](repeating: .legs, count: mesh.triangles.count)
            let grained = Self.texture(side: side) { x, y in
                SIMD3(repeating: 0.35 + 0.1 * sin(Float(y) * 0.7 + Float(x) * 0.05))
            }
            func spread(_ hex: String) throws -> Float {
                let baked = FinishBake.bake(
                    grained, mesh: mesh, parts: parts, upholstery: nil, legs: try #require(LabColor(srgbHex: hex)))
                let values = (20..<108).flatMap { y in (20..<108).map { Self.lab(baked.rgba, y * side + $0).x } }
                let mean = values.reduce(0, +) / Float(values.count)
                return (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(values.count)).squareRoot()
            }
            let (dark, light) = (try spread("5D402B"), try spread("C8AF8C"))
            #expect(abs(dark - light) / max(dark, light) < 0.15)
        }

        @Test func theGuttersAreFilledByPullPush() {
            let side = 64
            let mesh = Self.floor(side: side, split: true)
            let parts = [AppliedFinish.Part?](repeating: .upholstery, count: mesh.triangles.count)
            let source = Self.texture(side: side) { _, _ in SIMD3(1, 0, 0) }
            let flat = FabricSwatch(side: 8, linear: .init(repeating: SIMD3(0, 0.3, 0.3), count: 64), meters: 0.1)
            let baked = FinishBake.bake(source, mesh: mesh, parts: parts, upholstery: flat, legs: nil)
            // No texel keeps the old red, and the gutter between the charts is the charts' color.
            for i in 0..<(side * side) { #expect(baked.rgba[i * 4] < 40) }
            let gutter = Self.lab(baked.rgba, (side / 2) * side + side / 2)
            let chart = Self.lab(baked.rgba, (side / 2) * side + Int(0.2 * Float(side)))
            #expect(simd_length(gutter - chart) / max(1, chart.x) < 0.02)
        }

        @Test func aParallelBakeMatchesTheSerialOne() throws {
            let built = SyntheticFinishModel.build(.leggedStool(.init()))
            let split = FinishSplit.split(built.mesh, texture: built.texture)
            let walnut = try #require(LabColor(srgbHex: "5D402B"))
            let swatch = FabricSwatch.woven(LabColor(l: 70, a: 2, b: 10))
            let serial = FinishBake.bake(
                built.texture, mesh: built.mesh, parts: split.parts, upholstery: swatch, legs: walnut)
            let parallel = FinishBake.bake(
                built.texture, mesh: built.mesh, parts: split.parts, upholstery: swatch, legs: walnut, parallel: true)
            #expect(serial.rgba == parallel.rgba && serial.applied == parallel.applied)
        }
    }

    /// A swatch made to tile, and the made-up weave (decision 546).
    struct FabricSwatchTests {
        @Test func aSwatchImageIsMadeToTile() throws {
            let (width, height) = (200, 160)
            var rgba = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    let i = (y * width + x) * 4
                    rgba[i] = UInt8(40 + 180 * x / width)
                    rgba[i + 1] = UInt8(60 + 120 * y / height)
                    rgba[i + 2] = 90
                }
            }
            let swatch = try #require(FabricSwatch.fromImage(rgba, width: width, height: height, meters: nil))
            // The tile is the central crop, 0.8 of the short side, of an image whose width is the stated width
            // (decision 556): 128 of 200 pixels.
            #expect(swatch.side == FabricSwatch.side)
            #expect(abs(swatch.meters - FabricSwatch.defaultSwatchMeters * 128 / 200) < 1e-9)
            let stated = try #require(FabricSwatch.fromImage(rgba, width: width, height: height, meters: 0.25))
            #expect(abs(stated.meters - 0.16) < 1e-9)
            let n = swatch.side
            var inside: Float = 0
            for y in 0..<n {
                for x in 0..<(n - 1) { inside += simd_length(swatch.linear[y * n + x + 1] - swatch.linear[y * n + x]) }
            }
            inside /= Float(n * (n - 1))
            var seam: Float = 0
            for y in 0..<n { seam += simd_length(swatch.linear[y * n] - swatch.linear[y * n + n - 1]) }
            seam /= Float(n)
            #expect(seam <= inside)
            var seamDown: Float = 0
            for x in 0..<n { seamDown += simd_length(swatch.linear[x] - swatch.linear[(n - 1) * n + x]) }
            #expect(seamDown / Float(n) <= inside * 2)
        }

        @Test func aWovenSwatchMeansItsColor() {
            let color = LabColor(l: 66, a: 3, b: 12)
            let swatch = FabricSwatch.woven(color)
            let mean = swatch.meanColor
            let delta =
                ((mean.l - color.l) * (mean.l - color.l) + (mean.a - color.a) * (mean.a - color.a)
                + (mean.b - color.b) * (mean.b - color.b)).squareRoot()
            #expect(delta < 1)
            #expect(swatch.meters == FabricSwatch.defaultSwatchMeters)
        }
    }
#endif
