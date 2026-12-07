#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    @MainActor
    struct PlanCanvasTests {
        private func goodScene() throws -> PlanScene {
            let room = try fixtureCatalog.room("living-rect")
            let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
            return PlanSceneBuilder.build(room: room, layout: layout, report: report, options: PlanOptions())
        }

        /// A broken layout whose plan draws hard and soft failures, so both styles are drawn.
        private func brokenScene() throws -> PlanScene {
            let room = try fixtureCatalog.room("living-rect")
            let layout = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
            return PlanSceneBuilder.build(room: room, layout: layout, report: report, options: PlanOptions())
        }

        private func render(_ view: some View, width: Double, height: Double) throws -> CGImage {
            let renderer = ImageRenderer(content: view.frame(width: width, height: height))
            renderer.scale = 1
            return try #require(renderer.cgImage)
        }

        /// The RGBA bytes of `image`, drawn into an sRGB bitmap of its own size.
        private func pixels(_ image: CGImage) throws -> (bytes: [UInt8], width: Int, height: Int) {
            let width = image.width
            let height = image.height
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard
                    let context = CGContext(
                        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                        bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            #expect(drawn)
            return (bytes, width, height)
        }

        /// The share of a 40 × 30 grid of samples that differ from the background.
        private func drawnShare(_ image: CGImage, background: PlanTheme.Color) throws -> Double {
            let (bytes, width, height) = try pixels(image)
            var differing = 0
            for row in 0..<30 {
                for column in 0..<40 {
                    let x = (column * width + width / 2) / 40
                    let y = (row * height + height / 2) / 30
                    let offset = (y * width + x) * 4
                    let distance =
                        abs(Int(bytes[offset]) - background.red) + abs(Int(bytes[offset + 1]) - background.green)
                        + abs(Int(bytes[offset + 2]) - background.blue)
                    if distance > 12 { differing += 1 }
                }
            }
            return Double(differing) / 1200
        }

        private func writePNG(_ image: CGImage, name: String) throws {
            let directory = repoRoot.appending(path: "build/test-renders")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let bitmap = NSBitmapImageRep(cgImage: image)
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: directory.appending(path: name))
        }

        @Test func drawsAPlanWithItsReport() throws {
            let image = try render(PlanCanvas(scene: try goodScene()), width: 800, height: 600)
            #expect(image.width == 800 && image.height == 600)
            #expect(try drawnShare(image, background: PlanTheme.light.background) >= 0.02)
            try writePNG(image, name: "plan-canvas.png")
            let broken = try render(PlanCanvas(scene: try brokenScene()), width: 800, height: 600)
            try writePNG(broken, name: "plan-canvas-broken.png")
        }

        @Test func theBlueprintCanvasDrawsMonospacedText() throws {
            let room = try fixtureCatalog.room("living-rect")
            let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
            let scene = PlanSceneBuilder.build(
                room: room, layout: layout, report: report, options: PlanOptions(look: .blueprint))
            let image = try render(PlanCanvas(scene: scene), width: 800, height: 600)
            let background = PlanTheme.blueprintLight.background
            #expect(try drawnShare(image, background: background) >= 0.02)
            try writePNG(image, name: "plan-canvas-blueprint.png")
            // The same scene drawn with the classic look's text: the labels' pixels differ.
            var classic = scene
            classic.look = .classic
            let classicImage = try render(PlanCanvas(scene: classic), width: 800, height: 600)
            #expect(try pixels(image).bytes != pixels(classicImage).bytes)
        }

        /// A scene of one turned label, so its ink can be measured.
        private func turnedLabelScene() -> PlanScene {
            PlanScene(
                bounds: PlanScene.Size(width: 200, height: 200),
                elements: [
                    PlanScene.Element(
                        .verticalText(
                            lines: ["wall-1 · 14′ 0″"], position: PlanScene.Point(x: 100, y: 160), anchor: .start,
                            fontSize: 12, bold: false), style: .label, subject: "wall-1", halo: .ground)
                ], look: .blueprint)
        }

        @Test func verticalTextIsDrawnTurned() throws {
            let image = try render(PlanCanvas(scene: turnedLabelScene()), width: 200, height: 200)
            let (bytes, width, height) = try pixels(image)
            let background = PlanTheme.blueprintLight.background
            var minX = width
            var maxX = 0
            var minY = height
            var maxY = 0
            for y in 0..<height {
                for x in 0..<width {
                    let offset = (y * width + x) * 4
                    let distance =
                        abs(Int(bytes[offset]) - background.red) + abs(Int(bytes[offset + 1]) - background.green)
                        + abs(Int(bytes[offset + 2]) - background.blue)
                    guard distance > 60 else { continue }
                    minX = min(minX, x)
                    maxX = max(maxX, x)
                    minY = min(minY, y)
                    maxY = max(maxY, y)
                }
            }
            #expect(maxX > minX && maxY > minY)
            #expect(maxY - minY > 2 * (maxX - minX))
        }

        @Test func contentBoundsHoldVerticalText() throws {
            let scene = turnedLabelScene()
            let label = try #require(scene.elements.first)
            guard case .verticalText(let lines, let position, let anchor, let fontSize, _) = label.shape else {
                Issue.record("not turned text")
                return
            }
            let box = PlanScene.verticalTextBox(
                lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: true)
            let bounds = try #require(scene.contentBounds())
            #expect(bounds.minX <= box.minX && bounds.maxX >= box.maxX)
            #expect(bounds.minY <= box.minY && bounds.maxY >= box.maxY)
        }

        @Test func drawsTheDarkTheme() throws {
            let view = PlanCanvas(scene: try goodScene()).environment(\.colorScheme, .dark)
            let image = try render(view, width: 800, height: 600)
            #expect(try drawnShare(image, background: PlanTheme.dark.background) >= 0.02)
            try writePNG(image, name: "plan-canvas-dark.png")
        }

        @Test func aThumbnailLeavesOutTextAndAnnotations() throws {
            let scene = try brokenScene()
            let painter = PlanPainter(scene: scene, detail: .thumbnail, theme: .light, drag: nil)
            let drawn = scene.elements.filter(painter.includes)
            #expect(!drawn.isEmpty)
            for element in drawn {
                if case .text = element.shape { Issue.record("a thumbnail draws text: \(element)") }
                #expect(![.dimension, .ruler, .scaleBar, .axis, .label].contains(element.style), "\(element)")
            }
            #expect(drawn.contains { $0.style == .item })
            #expect(drawn.contains { $0.style == .violation })
            let full = PlanPainter(scene: scene, detail: .full, theme: .light, drag: nil)
            #expect(scene.elements.allSatisfy(full.includes))
            let image = try render(PlanCanvas(scene: scene, detail: .thumbnail), width: 240, height: 160)
            try writePNG(image, name: "plan-canvas-thumbnail.png")
        }

        @Test func aThumbnailIsFittedToTheFloor() throws {
            let scene = try goodScene()
            let painter = PlanPainter(scene: scene, detail: .thumbnail, theme: .light, drag: nil)
            let floor = try #require(painter.floorBounds)
            #expect(painter.region.minX < floor.minX && painter.region.maxX > floor.maxX)
            #expect(painter.region.maxX - painter.region.minX < scene.bounds.width)
        }

        /// A full plan fits the region given to the view, not the whole canvas (decision 298).
        @Test func aFullPlanFitsTheRegionGiven() throws {
            let scene = try goodScene()
            let content = try #require(scene.contentBounds(leavingOut: PlanPainter.cornerStyles))
            let painter = PlanPainter(scene: scene, detail: .full, theme: .light, drag: nil, fitted: content)
            #expect(painter.region == content)
            let size = CGSize(width: 800, height: 600)
            let fitted = painter.viewport(size: size, zoom: 1, pan: .zero).scale
            let whole = PlanPainter(scene: scene, detail: .full, theme: .light, drag: nil)
            #expect(fitted > whole.viewport(size: size, zoom: 1, pan: .zero).scale)
            // The region's corners land on the view's edges along the axis that limits the fit.
            let corner = painter.viewport(size: size, zoom: 1, pan: .zero).viewPoint(
                PlanScene.Point(x: 0, y: 0))
            #expect(abs(corner.x) < 1e-6 || abs(corner.y) < 1e-6)
            // The scale bar and the axis marker are left out of a fitted plan.
            #expect(!scene.elements.filter(painter.includes).contains { PlanPainter.cornerStyles.contains($0.style) })
            #expect(scene.elements.contains { $0.style == .scaleBar })
        }

        /// The arc's yaw convention: start 0 is down the page, and a sweep of 90 turns counterclockwise on the page,
        /// toward +x, so the quarter circle stays in the lower right quadrant.
        @Test func anArcTurnsTheSceneWay() {
            let center = PlanScene.Point(x: 0, y: 0)
            let quarter = PlanPainter.arc(center: center, radius: 10, startDegrees: 0, sweepDegrees: 90).boundingRect
            #expect(abs(quarter.minX) < 1e-6 && abs(quarter.minY) < 1e-6)
            #expect(abs(quarter.maxX - 10) < 1e-6 && abs(quarter.maxY - 10) < 1e-6)
            let back = PlanPainter.arc(center: center, radius: 10, startDegrees: 0, sweepDegrees: -90).boundingRect
            #expect(abs(back.minX + 10) < 1e-6 && abs(back.maxX) < 1e-6 && abs(back.maxY - 10) < 1e-6)
        }

        @Test func aDragMovesOnlyTheDraggedItemsDrawing() throws {
            let scene = try goodScene()
            let drag = PlanCanvas.Drag(itemIDs: ["armchair-1"], translation: Vec2(x: -1, z: -1))
            let painter = PlanPainter(scene: scene, detail: .full, theme: .light, drag: drag)
            let moved = scene.elements.filter { painter.dragOffset(for: $0) != nil }
            #expect(moved.contains { $0.style == .item })
            #expect(moved.allSatisfy { $0.subject == "armchair-1" })
            #expect(moved.count == scene.elements.filter { $0.subject == "armchair-1" }.count)
            let offset = try #require(moved.first.flatMap(painter.dragOffset))
            #expect(offset.width == -100 && offset.height == -100)
            let still = try render(PlanCanvas(scene: scene), width: 800, height: 600)
            let dragged = try render(PlanCanvas(scene: scene, drag: drag), width: 800, height: 600)
            try writePNG(dragged, name: "plan-canvas-drag.png")
            #expect(try pixels(still).bytes != (try pixels(dragged).bytes))
        }

        /// Hit-testing goes through the region drawn: a thumbnail's starts at the floor, not at the canvas's (0, 0), so
        /// the view's center is the region's center.
        @Test func aViewPointMapsToTheSceneThroughTheRegion() throws {
            let scene = try goodScene()
            let painter = PlanPainter(scene: scene, detail: .thumbnail, theme: .light, drag: nil)
            let region = painter.region
            #expect(region.minX > 0 && region.minY > 0)
            let size = CGSize(width: 240, height: 160)
            let center = painter.scenePoint(viewX: 120, viewY: 80, size: size, zoom: 1, pan: .zero)
            #expect(abs(center.x - region.center.x) < 1e-9 && abs(center.y - region.center.y) < 1e-9)
            let zoomed = painter.scenePoint(
                viewX: 120 + 30, viewY: 80 - 10, size: size, zoom: 2, pan: CGSize(width: 30, height: -10))
            #expect(abs(zoomed.x - region.center.x) < 1e-9 && abs(zoomed.y - region.center.y) < 1e-9)
        }
    }
#endif
