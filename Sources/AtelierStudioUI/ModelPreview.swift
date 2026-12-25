#if os(macOS)
    import AppKit
    import AtelierUSD
    import Foundation
    import ImageIO
    import SceneKit
    import simd

    /// A model drawn off screen by SceneKit, turned as the capture sheet turns it, standing on a floor with an arrow at
    /// its front (+z), seen from in front, a little to the right and above (decision 427). Drawn to an image rather than
    /// in a live view: the window's snapshot renders layers, not Metal, so `--screenshot` could not show a live view,
    /// and a still image costs nothing between turns. One actor holds the scene, so a model is loaded once and drawn
    /// again for each turn off the main actor.
    actor ModelPreview {
        private let scene = SCNScene()
        private let turn = SCNNode()
        private let center = SCNNode()
        private let camera = SCNNode()
        private let floor = SCNNode()
        private let arrow = SCNNode()
        private let renderer: SCNRenderer

        /// The model at `model` stood up in meters with its textures where SceneKit reads them, written into `folder`
        /// (`PieceModelPreview`, decision 680); the model as it is when that copy cannot be written. Blocks while the
        /// copy is written, so call it off the main actor.
        static func upright(modelAt model: URL, in folder: URL) -> ModelPreview? {
            let upright = folder.appending(path: "preview-\(UUID().uuidString).usdz")
            guard (try? PieceModelPreview.write(modelAt: model, to: upright)) != nil else {
                return ModelPreview(modelAt: model)
            }
            return ModelPreview(modelAt: upright)
        }

        /// Loads the model at `url`; `nil` when SceneKit cannot read it or no Metal device exists.
        init?(modelAt url: URL) {
            // SceneKit reads a USDZ through Model I/O, whose stage takes its turn with ours (decision 1720).
            let read = USDWork.exclusively { autoreleasepool { try? SCNScene(url: url, options: nil) } }
            guard let device = MTLCreateSystemDefaultDevice(), let loaded = read else { return nil }
            renderer = SCNRenderer(device: device, options: nil)
            renderer.scene = scene
            renderer.autoenablesDefaultLighting = false
            scene.background.contents = NSColor(calibratedWhite: 0.93, alpha: 1)
            for child in loaded.rootNode.childNodes { turn.addChildNode(child) }
            center.addChildNode(turn)
            scene.rootNode.addChildNode(center)

            let ambient = SCNNode()
            ambient.light = SCNLight()
            ambient.light?.type = .ambient
            ambient.light?.intensity = 450
            scene.rootNode.addChildNode(ambient)
            let key = SCNNode()
            key.light = SCNLight()
            key.light?.type = .directional
            key.light?.intensity = 900
            key.eulerAngles = SCNVector3(-0.9, 0.5, 0)
            scene.rootNode.addChildNode(key)

            camera.camera = SCNCamera()
            camera.camera?.zNear = 0.01
            camera.camera?.zFar = 100
            camera.camera?.fieldOfView = 30
            scene.rootNode.addChildNode(camera)
            renderer.pointOfView = camera
            scene.rootNode.addChildNode(floor)
            scene.rootNode.addChildNode(arrow)
        }

        /// The model turned by `yawDegrees` about +Y, as `PieceModelNormalizer` will turn it, drawn `size` points at
        /// `scale` pixels a point; without the front arrow when `showsArrow` is false, as the style judge sees it
        /// (decision 1062). `sidebar` draws it as the sidebar's thumbnail does (decision 1395): no arrow and no floor,
        /// on a clear background, from further to the side and back, so a three-quarter view fits the square.
        func image(
            turnedBy yawDegrees: Double, size: CGSize, scale: CGFloat, showsArrow: Bool = true, sidebar: Bool = false
        ) -> CGImage? {
            arrow.isHidden = !showsArrow || sidebar
            floor.isHidden = sidebar
            scene.background.contents = sidebar ? NSColor.clear : NSColor(calibratedWhite: 0.93, alpha: 1)
            turn.eulerAngles = SCNVector3(0, CGFloat(yawDegrees * .pi / 180), 0)
            center.position = SCNVector3Zero
            let (low, high) = center.boundingBox
            let middle = SCNVector3((low.x + high.x) / 2, low.y, (low.z + high.z) / 2)
            center.position = SCNVector3(-middle.x, -middle.y, -middle.z)
            let width = Double(high.x - low.x)
            let depth = Double(high.z - low.z)
            let height = Double(high.y - low.y)
            let reach = max(width, depth, height, 0.1)

            // The floor, a little beyond the model, and the front arrow on it, before the model's front edge.
            let plane = SCNPlane(width: CGFloat(width + reach), height: CGFloat(depth + reach * 1.2))
            plane.firstMaterial?.diffuse.contents = NSColor(calibratedWhite: 0.82, alpha: 1)
            plane.firstMaterial?.isDoubleSided = true
            floor.geometry = plane
            floor.eulerAngles = SCNVector3(-CGFloat.pi / 2, 0, 0)
            floor.position = SCNVector3(0, -0.001, CGFloat(reach * 0.1))
            let head = reach * 0.12
            let path = NSBezierPath()
            path.move(to: CGPoint(x: 0, y: head))
            path.line(to: CGPoint(x: head * 0.8, y: 0))
            path.line(to: CGPoint(x: head * 0.25, y: 0))
            path.line(to: CGPoint(x: head * 0.25, y: -head * 0.8))
            path.line(to: CGPoint(x: -head * 0.25, y: -head * 0.8))
            path.line(to: CGPoint(x: -head * 0.25, y: 0))
            path.line(to: CGPoint(x: -head * 0.8, y: 0))
            path.close()
            let shape = SCNShape(path: path, extrusionDepth: 0.002)
            shape.firstMaterial?.diffuse.contents = NSColor(calibratedRed: 0.85, green: 0.35, blue: 0.15, alpha: 1)
            arrow.geometry = shape
            // The shape's +y points along +z once laid flat, so the arrow points toward the front.
            arrow.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
            arrow.position = SCNVector3(0, 0.002, CGFloat(depth / 2 + head * 1.1))

            if sidebar {
                // A three-quarter view from the front and a little above, the model's middle in the middle.
                let distance = reach * 3.1
                camera.position = SCNVector3(
                    CGFloat(distance * 0.62), CGFloat(height * 0.5 + distance * 0.42), CGFloat(distance * 0.66))
                camera.look(at: SCNVector3(0, CGFloat(height * 0.45), 0))
            } else {
                // The judge's picture keeps its distance, so its readings stay comparable (decision 1556).
                let distance =
                    showsArrow
                    ? Self.sheetDistance(
                        width: width, depth: depth, height: height, yawDegrees: yawDegrees,
                        aspect: size.width / max(size.height, 1)) : reach * 2.6
                camera.position = SCNVector3(
                    CGFloat(distance * 0.45), CGFloat(height * 0.5 + distance * 0.5), CGFloat(distance * 0.85))
                camera.look(at: SCNVector3(0, CGFloat(height * 0.35), 0))
            }
            let pixels = CGSize(width: size.width * scale, height: size.height * scale)
            let image = renderer.snapshot(atTime: 0, with: pixels, antialiasingMode: .multisampling4X)
            return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }

        /// How far back the sheets' camera stands, in meters: 2.6 times the model's longest side, and further by
        /// twentieths until every corner of the turned model's box is inside the picture with 4% to spare on each side
        /// (decision 1556). `aspect` is the picture's width over its height.
        static func sheetDistance(
            width: Double, depth: Double, height: Double, yawDegrees: Double, aspect: Double
        ) -> Double {
            let nearest = max(width, depth, height, 0.1) * 2.6
            let yaw = yawDegrees * .pi / 180
            let corners = [-0.5, 0.5].flatMap { x in
                [-0.5, 0.5].flatMap { z in
                    [0.0, 1.0].map { y in
                        SIMD3(
                            x * width * cos(yaw) + z * depth * sin(yaw), y * height,
                            z * depth * cos(yaw) - x * width * sin(yaw))
                    }
                }
            }
            let halfHeight = tan(15 * Double.pi / 180) * 0.92
            var distance = nearest
            for _ in 0..<40 {
                let eye = SIMD3(distance * 0.45, height * 0.5 + distance * 0.5, distance * 0.85)
                let forward = simd_normalize(SIMD3(0, height * 0.35, 0) - eye)
                let right = simd_normalize(simd_cross(forward, SIMD3(0, 1, 0)))
                let up = simd_cross(right, forward)
                let fits = corners.allSatisfy { corner in
                    let ray = corner - eye
                    let away = simd_dot(ray, forward)
                    return away > 0 && abs(simd_dot(ray, up)) <= away * halfHeight
                        && abs(simd_dot(ray, right)) <= away * halfHeight * aspect
                }
                if fits { break }
                distance += nearest * 0.05
            }
            return distance
        }

        /// Writes `image` as a PNG at `url`; whether it was written.
        static func writePNG(_ image: CGImage, to url: URL) -> Bool {
            guard
                let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
            else { return false }
            CGImageDestinationAddImage(destination, image, nil)
            return CGImageDestinationFinalize(destination)
        }
    }
#endif
