#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    /// The grid's cost a frame (decision 411): `living-dining-open`, full detail, 1200 × 900 points at backing scale
    /// 2, a drag offset changing each run, 5 warm-up runs, then 50 timed frames with the grid and 50 without, each
    /// frame drawn and rasterized by an `ImageRenderer`. Timings mean something only in a release build
    /// (`just solver-targets` runs it there); a debug build only checks that it runs.
    @MainActor
    struct GridCostTests {
        /// The median frame on Task 72's commit, before the blueprint look and the grid, measured as this test measures,
        /// in release on the owner's 12-core Mac on 2026-12-07: 1.008 ms, the median of 50 frames after 5 warm-up.
        static let baselineMilliseconds = 1.008

        /// The median of `runs` timed frames after 5 untimed ones, in milliseconds.
        static func medianFrame(grid: Bool, runs: Int) throws -> Double {
            let room = try fixtureCatalog.room("living-dining-open")
            let layout = try fixtureCatalog.layout(room: "living-dining-open", variant: "good")
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
            let scene = PlanSceneBuilder.build(
                room: room, layout: layout, report: report, options: StudioModel.planOptions)
            let tiles = grid ? GridTileCache() : nil
            var times: [Double] = []
            for run in 0..<(runs + 5) {
                let drag = PlanCanvas.Drag(itemIDs: ["sofa-1"], translation: Vec2(x: Double(run) * 0.01, z: 0))
                let painter = PlanPainter(
                    scene: scene, detail: .full, theme: .blueprintLight, drag: drag, tiles: tiles, backingScale: 2)
                let renderer = ImageRenderer(
                    content: Canvas { context, size in
                        painter.draw(in: &context, size: size, zoom: 1, pan: .zero)
                    }.frame(width: 1200, height: 900))
                renderer.scale = 2
                let start = ContinuousClock.now
                _ = renderer.cgImage
                let elapsed = ContinuousClock.now - start
                if run >= 5 {
                    times.append(
                        Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1e3)
                }
            }
            let sorted = times.sorted()
            return sorted[sorted.count / 2]
        }

        @Test func theGridCostsUnderOneMillisecondAFrame() throws {
            #if DEBUG
                // Debug timings are not comparable; check that both paths run.
                #expect(try Self.medianFrame(grid: true, runs: 1) > 0)
                #expect(try Self.medianFrame(grid: false, runs: 1) > 0)
            #else
                let without = try Self.medianFrame(grid: false, runs: 50)
                let with = try Self.medianFrame(grid: true, runs: 50)
                print("GridCostTests: \(without) ms a frame without the grid, \(with) ms with it")
                #expect(with - without < 1.0, "the grid costs \(with - without) ms a frame")
                #expect(with < Self.baselineMilliseconds + 1.0, "a frame takes \(with) ms")
            #endif
        }
    }
#endif
