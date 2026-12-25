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

        /// The grid's and a thumbnail's box hold the closets' floors with the room's; a room without closets keeps its
        /// own (decision 1325).
        @Test func aClosetsFloorIsFloor() throws {
            func painter(_ room: String) throws -> (PlanPainter, PlanScene) {
                let scene = PlanSceneBuilder.build(
                    room: try fixtureCatalog.room(room), layout: nil, report: nil,
                    options: StudioModel.thumbnailOptions)
                return (PlanPainter(scene: scene, detail: .thumbnail, theme: .light, drag: nil), scene)
            }
            let (closets, scene) = try painter("bedroom-closets")
            let frame = try #require(scene.frame)
            let bounds = try #require(closets.floorBounds)
            for corner in [Vec2(x: 0, z: -1.914), Vec2(x: 4.384, z: 3.81), Vec2(x: 0, z: 3.96)] {
                let point = frame.scenePoint(corner)
                #expect(point.x >= bounds.minX - 1e-6 && point.x <= bounds.maxX + 1e-6)
                #expect(point.y >= bounds.minY - 1e-6 && point.y <= bounds.maxY + 1e-6)
            }
            let (plain, plainScene) = try painter("bedroom-rect")
            let floor = try #require(plainScene.elements.first { $0.style == .floor })
            #expect(plain.floorBounds == PlanPainter.bounds(floor.shape))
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

        // MARK: The blueprint canvas (decision 411)

        private func blueprintScene(_ variant: String = "good", options: PlanOptions = PlanOptions(look: .blueprint))
            throws -> PlanScene
        {
            let room = try fixtureCatalog.room("living-rect")
            let layout = try fixtureCatalog.layout(room: "living-rect", variant: variant)
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
            return PlanSceneBuilder.build(room: room, layout: layout, report: report, options: options)
        }

        /// A view rendered at 2 pixels a point, as on a Retina display.
        private func renderRetina(_ view: some View, width: Double, height: Double) throws -> CGImage {
            let renderer = ImageRenderer(content: view.frame(width: width, height: height))
            renderer.scale = 2
            return try #require(renderer.cgImage)
        }

        /// The color at a view point of a 2× image.
        private func color(_ image: CGImage, at point: CGPoint) throws -> PlanTheme.Color {
            let (bytes, width, _) = try pixels(image)
            let offset = (Int(point.y * 2) * width + Int(point.x * 2)) * 4
            return PlanTheme.Color(
                hex: (Int(bytes[offset]) << 16) | (Int(bytes[offset + 1]) << 8) | Int(bytes[offset + 2]))
        }

        private func distance(_ a: PlanTheme.Color, _ b: PlanTheme.Color) -> Int {
            abs(a.red - b.red) + abs(a.green - b.green) + abs(a.blue - b.blue)
        }

        /// A room point's view point in a pane of `size`, as the canvas draws `scene`.
        private func viewPoint(_ room: Vec2, scene: PlanScene, size: CGSize) throws -> CGPoint {
            let frame = try #require(scene.frame)
            let painter = PlanPainter(scene: scene, detail: .full, theme: .blueprintLight, drag: nil)
            let region = painter.region
            let point = frame.scenePoint(room)
            let view = painter.viewport(size: size, zoom: 1, pan: .zero).viewPoint(
                PlanScene.Point(x: point.x - region.minX, y: point.y - region.minY))
            return CGPoint(x: view.x, y: view.y)
        }

        @Test func theBlueprintCanvasPaintsTheGround() throws {
            let scene = try blueprintScene()
            for (scheme, ground) in [(ColorScheme.light, 0xE8EEF6), (.dark, 0x0F2740)] {
                let image = try renderRetina(
                    PlanCanvas(scene: scene).environment(\.colorScheme, scheme), width: 800, height: 600)
                // The most common color of the top-left corner's 10 × 10 points, where a grid mark may fall.
                var counts: [Int: Int] = [:]
                for x in 0..<10 {
                    for y in 0..<10 {
                        let color = try color(image, at: CGPoint(x: x, y: y))
                        counts[(color.red << 16) | (color.green << 8) | color.blue, default: 0] += 1
                    }
                }
                #expect(counts.max { $0.value < $1.value }?.key == ground, "\(scheme)")
            }
        }

        @Test func theGridIsDrawnOverTheFloorAtTheRoomsOrigin() throws {
            let scene = try blueprintScene()
            let size = CGSize(width: 800, height: 600)
            let image = try renderRetina(PlanCanvas(scene: scene), width: size.width, height: size.height)
            let floor = try #require(PlanTheme.blueprintLight.style(.floor).fill)
            // Five feet from the origin each way: open floor, on a dot.
            let dot = try viewPoint(Vec2(x: 5 * 0.3048, z: 5 * 0.3048), scene: scene, size: size)
            #expect(distance(try color(image, at: dot), floor) > 12)
            let between = try viewPoint(Vec2(x: 5.5 * 0.3048, z: 5 * 0.3048), scene: scene, size: size)
            #expect(distance(try color(image, at: between), floor) <= 3)
        }

        @Test func theGridIsDrawnUnderTheItems() throws {
            let scene = try blueprintScene()
            let size = CGSize(width: 800, height: 600)
            let image = try renderRetina(PlanCanvas(scene: scene), width: size.width, height: size.height)
            let fill = try #require(PlanTheme.blueprintLight.style(.item).fill)
            // 4 ft by 15 ft: inside sofa-1, clear of its label and front marker.
            let point = try viewPoint(Vec2(x: 4 * 0.3048, z: 15 * 0.3048), scene: scene, size: size)
            #expect(distance(try color(image, at: point), fill) <= 3)
        }

        @Test func aThumbnailHasNoGrid() throws {
            let scene = try blueprintScene(options: StudioModel.thumbnailOptions)
            let painter = PlanPainter(
                scene: scene, detail: .thumbnail, theme: .blueprintLight, drag: nil, tiles: GridTileCache())
            let image = try renderRetina(
                Canvas { context, size in painter.draw(in: &context, size: size, zoom: 1, pan: .zero) }, width: 400,
                height: 300)
            _ = image
            #expect(painter.tiles?.made == 0)
        }

        @Test func aThumbnailDrawsNoTagBox() throws {
            var options = StudioModel.thumbnailOptions
            options.showTags = true
            let scene = try blueprintScene("chair-in-door-swing", options: options)
            #expect(scene.elements.contains { $0.style == .violationTag })
            let painter = PlanPainter(scene: scene, detail: .thumbnail, theme: .blueprintLight, drag: nil)
            for element in scene.elements
            where [.violationTag, .softViolationTag, .dimensionBreak].contains(element.style) {
                #expect(!painter.includes(element), "\(element)")
            }
            #expect(StudioModel.thumbnailOptions.showTags == false)
        }

        @Test func turnedTextIsLeftOutOfAThumbnail() throws {
            let scene = try blueprintScene()
            let turned = scene.elements.filter { if case .verticalText = $0.shape { true } else { false } }
            #expect(!turned.isEmpty)
            let painter = PlanPainter(scene: scene, detail: .thumbnail, theme: .blueprintLight, drag: nil)
            #expect(turned.allSatisfy { !painter.includes($0) })
        }

        /// A solid green image, as a rug's image.
        private func greenImage() throws -> CGImage {
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(
                CGContext(
                    data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
            return try #require(context.makeImage())
        }

        private func rugImages(_ variant: String = "good") throws -> [String: PlanCanvas.RugImage] {
            let rug = try #require(try fixtureCatalog.layout(room: "living-rect", variant: variant).item("rug-1"))
            return ["rug-1": PlanCanvas.RugImage(image: try greenImage(), quarterTurns: 0, item: rug)]
        }

        /// Open rug, clear of the coffee table, the armchair and every label.
        private let onTheRug = Vec2(x: 0.9, z: 2.25)

        @Test func theBlueprintCanvasDrawsTheImage() throws {
            let scene = try blueprintScene()
            let size = CGSize(width: 800, height: 600)
            let image = try renderRetina(
                PlanCanvas(scene: scene, rugImages: try rugImages()), width: size.width, height: size.height)
            let point = try viewPoint(onTheRug, scene: scene, size: size)
            #expect(distance(try color(image, at: point), PlanTheme.Color(hex: 0x00FF00)) <= 6)
            // Outside the rug, the floor.
            let outside = try viewPoint(Vec2(x: 0.9, z: 1.9), scene: scene, size: size)
            #expect(distance(try color(image, at: outside), PlanTheme.Color(hex: 0x00FF00)) > 100)
        }

        /// Text over the rug's image stands on a plate in its halo's color; the same text with no image, and text on an
        /// item, has none; text that runs off an item onto the image has one (decision 1760).
        @Test func textOverTheImageStandsOnAPlate() throws {
            let scene = try blueprintScene()
            let images = try rugImages()
            func painter(_ images: [String: PlanCanvas.RugImage], drag: PlanCanvas.Drag? = nil) -> PlanPainter {
                PlanPainter(scene: scene, detail: .full, theme: .blueprintLight, drag: drag, rugImages: images)
            }
            let texts = scene.elements.filter { $0.shape.textLines != nil }
            let onRug = texts.filter { $0.halo == .rug }
            #expect(!onRug.isEmpty)
            for element in onRug {
                #expect(painter(images).plate(under: element) != nil, "\(element)")
                #expect(painter([:]).plate(under: element) == nil, "\(element)")
            }
            // The sofa's label stands on the sofa's own fill.
            let sofa = try #require(texts.first { $0.subject == "sofa-1" && $0.halo == .item })
            #expect(painter(images).plate(under: sofa) == nil)
            #expect(texts.filter { $0.halo == .ground }.allSatisfy { painter(images).plate(under: $0) == nil })

            // Any text moved to straddle the sofa's edge over the rug.
            let sofaBox = try #require(
                scene.elements.first { $0.style == .item && $0.subject == "sofa-1" }
                    .flatMap { PlanPainter.bounds($0.shape) })
            for (x, stands) in [(sofaBox.maxX, true), (sofaBox.maxX - 80, false)] {
                var straddling = sofa
                straddling.shape = .text(
                    lines: ["lamp"], position: PlanScene.Point(x: x, y: sofaBox.minY + 12), anchor: .middle,
                    fontSize: 10, bold: false)
                #expect((painter(images).plate(under: straddling) != nil) == stands)
            }

            // The rug dragged out from under another item's label, or its own label with it.
            let away = PlanCanvas.Drag(itemIDs: ["rug-1"], translation: Vec2(x: 40, z: 0))
            for element in onRug {
                let plate = painter(images, drag: away).plate(under: element)
                #expect((plate != nil) == (element.subject == "rug-1"), "\(element)")
            }

            // On the screen: a corner of the plate, clear of the letters, is the rug's fill and not the image.
            let label = try #require(onRug.first)
            let plate = try #require(painter(images).plate(under: label))
            let size = CGSize(width: 1600, height: 1200)
            let image = try renderRetina(
                PlanCanvas(scene: scene, rugImages: images), width: size.width, height: size.height)
            let viewport = painter(images).viewport(size: size, zoom: 1, pan: .zero)
            let corner = viewport.viewPoint(
                PlanScene.Point(x: (plate.minX + plate.maxX) / 2, y: plate.minY + 0.8))
            let fill = try #require(PlanTheme.blueprintLight.style(.rug).fill)
            #expect(distance(try color(image, at: CGPoint(x: corner.x, y: corner.y)), fill) <= 6)
        }

        @Test func theClassicLookDrawsNoImage() throws {
            let scene = try goodScene()
            let size = CGSize(width: 800, height: 600)
            let plain = try renderRetina(PlanCanvas(scene: scene), width: size.width, height: size.height)
            let given = try renderRetina(
                PlanCanvas(scene: scene, rugImages: try rugImages()), width: size.width, height: size.height)
            #expect(try pixels(plain).bytes == pixels(given).bytes)
        }

        @Test func theSelectedItemIsFilledInTheSelectionColor() throws {
            let scene = try blueprintScene()
            let size = CGSize(width: 800, height: 600)
            let image = try renderRetina(
                PlanCanvas(scene: scene, selectedItemIDs: ["sofa-1"]), width: size.width, height: size.height)
            let point = try viewPoint(Vec2(x: 4 * 0.3048, z: 15 * 0.3048), scene: scene, size: size)
            #expect(distance(try color(image, at: point), PlanTheme.Color(hex: 0xDCE8FC)) <= 3)
        }

        /// A ceiling light's fixture symbol takes the selection too, so a selected light shows on the canvas.
        @Test func aSelectedCeilingLightIsDrawnSelected() throws {
            let room = try fixtureCatalog.room("office-small")
            let layout = try fixtureCatalog.layout(room: "office-small", variant: "good")
            let scene = PlanSceneBuilder.build(
                room: room, layout: layout, report: RuleCatalog.standard.evaluate(room: room, layout: layout),
                options: PlanOptions(look: .blueprint))
            let painter = PlanPainter(
                scene: scene, detail: .full, theme: .blueprintLight, drag: nil, selectedItemIDs: ["ceiling-light-1"])
            let fixture = scene.elements.filter { $0.subject == "ceiling-light-1" && $0.style == .ceilingFixture }
            #expect(!fixture.isEmpty)
            #expect(
                fixture.contains { element in
                    if case .circle = element.shape { return painter.isSelected(element) }
                    return false
                })
            let unselected = PlanPainter(scene: scene, detail: .full, theme: .blueprintLight, drag: nil)
            #expect(fixture.allSatisfy { !unselected.isSelected($0) })
        }

        @Test func aSelectedItemsLabelHaloesInTheSelectionFill() throws {
            let scene = try blueprintScene()
            let painter = PlanPainter(
                scene: scene, detail: .full, theme: .blueprintDark, drag: nil, selectedItemIDs: ["sofa-1"])
            let label = try #require(scene.elements.first { $0.subject == "sofa-1" && $0.shape.textLines != nil })
            #expect(label.halo == .item)
            #expect(painter.halo(of: label) == PlanTheme.Color(hex: 0x3370B2))
            let unselected = PlanPainter(scene: scene, detail: .full, theme: .blueprintDark, drag: nil)
            #expect(unselected.halo(of: label) == PlanTheme.blueprintDark.style(.item).fill)
        }

        @Test func aDraggedSelectionMovesWithTheItem() throws {
            let scene = try blueprintScene()
            let size = CGSize(width: 800, height: 600)
            let drag = PlanCanvas.Drag(itemIDs: ["sofa-1"], translation: Vec2(x: 0, z: -1.2))
            let image = try renderRetina(
                PlanCanvas(scene: scene, drag: drag, selectedItemIDs: ["sofa-1"]), width: size.width,
                height: size.height)
            // The sofa's selected fill, 1.2 m up the page from where it stands.
            let point = try viewPoint(Vec2(x: 0.85, z: 15 * 0.3048 - 1.2), scene: scene, size: size)
            #expect(distance(try color(image, at: point), PlanTheme.Color(hex: 0xDCE8FC)) <= 3)
        }

        @Test func theTileIsMadeOncePerScale() throws {
            let scene = try blueprintScene()
            let tiles = GridTileCache()
            for step in 0..<10 {
                let drag = PlanCanvas.Drag(itemIDs: ["sofa-1"], translation: Vec2(x: Double(step) * 0.05, z: 0))
                let painter = PlanPainter(
                    scene: scene, detail: .full, theme: .blueprintLight, drag: drag, tiles: tiles)
                _ = try renderRetina(
                    Canvas { context, size in painter.draw(in: &context, size: size, zoom: 1, pan: .zero) },
                    width: 800, height: 600)
            }
            #expect(tiles.made == 1)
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
