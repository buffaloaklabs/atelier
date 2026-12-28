#if os(macOS)
    import AppKit
    import AtelierStudio
    import AtelierUSD
    import SceneKit
    import SwiftUI

    /// The room in 3D in the canvas's place (decision 834): the scene the model exported, drawn by SceneKit with its own
    /// camera control (orbit, pan, zoom), read-only, with Send to Vision Pro in its top-right corner, a spinner from the
    /// start of an export until its scene is on screen, and the reason when one fails.
    struct Room3DView: View {
        @Bindable var model: StudioModel
        @Environment(\.studioColors) private var colors

        /// Only what is on the layout is sent, never a preview's products (decision 1891).
        private var canSend: Bool { model.canSend && model.productPreview == nil }

        var body: some View {
            HStack(spacing: 0) {
                canvas
                if let preview = model.productPreview {
                    Rectangle().fill(colors.border).frame(width: 1)
                    ProductPreviewPanel(model: model, preview: preview).frame(width: 300)
                }
            }
        }

        private var canvas: some View {
            ZStack {
                if let scene = model.room3D.scene {
                    RoomSceneCanvas(
                        scene: scene, background: NSColor(colors.card), request: model.room3DCameraRequest,
                        loading: { file in model.room3DLoadingFile = file },
                        drawn: { file in
                            model.room3DDrawnFile = file
                            if model.room3DLoadingFile == file { model.room3DLoadingFile = nil }
                        },
                        failed: { file in model.room3DLoadFailed(file) }
                    )
                    .accessibilityElement()
                    .accessibilityLabel("\(model.selectedRoomName) in 3D")
                    .accessibilityValue(model.spokenSummary)
                } else {
                    colors.card
                    if !model.isDrawingRoom3D, let failure = model.room3D.failure {
                        Text(failure)
                            .foregroundStyle(colors.secondaryText)
                            .multilineTextAlignment(.center)
                            .padding(40)
                    }
                }
                if model.isDrawingRoom3D, model.room3DDrawnFile == nil {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Drawing the room in 3D…").foregroundStyle(colors.secondaryText)
                    }
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topLeading) {
                if let active = model.activeVariant {
                    PaneTitle(title: model.layoutName(active), caption: model.productPreview == nil ? "3D" : "Preview")
                        .padding(14)
                }
            }
            .overlay(alignment: .topTrailing) {
                Button {
                    Task { await model.sendToVisionPro() }
                } label: {
                    CanvasPill {
                        Label("Send to Vision Pro", systemImage: "visionpro")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(colors.text)
                    }
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .opacity(canSend ? 1 : 0.5)
                .help(
                    model.productPreview == nil
                        ? "See the layout at full size on Apple Vision Pro" : ProductPreviewText.sendWaits
                )
                .padding(14)
            }
            .overlay(alignment: .bottomLeading) {
                if model.room3D.scene != nil,
                    model.isDrawingRoom3D ? model.room3DDrawnFile != nil : model.room3D.failure != nil
                {
                    CanvasPill {
                        HStack(spacing: 8) {
                            if model.isDrawingRoom3D {
                                ProgressView().controlSize(.small)
                                Text("Drawing the changes…").font(.callout)
                            } else if let failure = model.room3D.failure {
                                Text(failure).font(.callout).lineLimit(2)
                            }
                        }
                    }
                    .padding(14)
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if model.room3D.scene != nil {
                    CanvasPill {
                        Text("Drag to orbit · Scroll to zoom")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(colors.secondaryText)
                    }
                    .padding(14)
                    .allowsHitTesting(false)
                }
            }
        }
    }

    /// The scene in an `SCNView` with SceneKit's camera control. A new file is loaded off the main actor; the camera
    /// stays where the person put it while the room drawn is the same, else starts from a three-quarter view from above.
    struct RoomSceneCanvas: NSViewRepresentable {
        let scene: StudioModel.Room3DScene
        let background: NSColor
        /// The last camera move asked for by command (decision 1710).
        var request: Room3DCameraRequest?
        /// Told each file as SceneKit starts loading it, so it is not removed under the load.
        let loading: @MainActor (URL) -> Void
        /// Told each file once SceneKit has loaded and shows it.
        let drawn: @MainActor (URL) -> Void
        /// Told a file SceneKit could not read.
        let failed: @MainActor (URL) -> Void

        /// A request made before this view was is not its own.
        func makeCoordinator() -> Coordinator { Coordinator(request: request) }

        func makeNSView(context: Context) -> SCNView {
            let view = SCNView(frame: .zero)
            view.allowsCameraControl = true
            view.defaultCameraController.interactionMode = .orbitTurntable
            view.defaultCameraController.inertiaEnabled = true
            view.autoenablesDefaultLighting = false
            view.antialiasingMode = .multisampling4X
            view.backgroundColor = background
            return view
        }

        func updateNSView(_ view: SCNView, context: Context) {
            view.backgroundColor = background
            context.coordinator.show(scene, in: view, loading: loading, drawn: drawn, failed: failed)
            context.coordinator.take(request, in: view)
        }

        static func dismantleNSView(_ view: SCNView, coordinator: Coordinator) {
            coordinator.loading?.cancel()
        }

        /// The exported room at `url`, `nil` when it cannot be read. SceneKit gives an empty scene and no error for a USD
        /// file it cannot read, and an exported room always has a floor, so a scene with no shape in it is unread.
        nonisolated static func room(at url: URL) -> SCNScene? {
            let read = USDWork.exclusively { autoreleasepool { try? SCNScene(url: url, options: nil) } }
            guard let scene = read else { return nil }
            let shapes = scene.rootNode.childNodes { node, stop in
                guard node.geometry != nil else { return false }
                stop.pointee = true
                return true
            }
            return shapes.isEmpty ? nil : scene
        }

        @MainActor
        final class Coordinator {
            private var file: URL?
            /// The room last put on screen, not the last exported: a load canceled by a newer scene drew nothing
            /// (decision 1604).
            private var stagedRoom: StudioModel.Room3DRoomKey?
            var loading: Task<Void, Never>?
            private var request: Room3DCameraRequest?

            init(request: Room3DCameraRequest?) { self.request = request }

            /// Moves the camera when `new` is not the request last taken.
            func take(_ new: Room3DCameraRequest?, in view: SCNView) {
                guard let new, new != request else { return }
                request = new
                RoomSceneCanvas.move(view, new.move)
            }

            func show(
                _ scene: StudioModel.Room3DScene, in view: SCNView, loading started: @MainActor (URL) -> Void,
                drawn: @escaping @MainActor (URL) -> Void, failed: @escaping @MainActor (URL) -> Void
            ) {
                guard scene.file != file else { return }
                file = scene.file
                started(scene.file)
                loading?.cancel()
                let url = scene.file
                loading = Task { [weak self, weak view] in
                    let loaded = await Task.detached(executorPreference: USDWork.executor) {
                        LoadedScene(scene: RoomSceneCanvas.room(at: url))
                    }.value
                    guard !Task.isCancelled, let self, let view else { return }
                    guard let room = loaded.scene else {
                        failed(url)
                        return
                    }
                    RoomSceneCanvas.stage(room, in: view, keepingCamera: self.stagedRoom == scene.room)
                    self.stagedRoom = scene.room
                    drawn(url)
                }
            }
        }

        /// Lights `room`, points a camera at it and shows it in `view`, the camera where `view`'s was when
        /// `keepingCamera` and it had one.
        static func stage(_ room: SCNScene, in view: SCNView, keepingCamera: Bool) {
            let ambient = SCNNode()
            ambient.light = SCNLight()
            ambient.light?.type = .ambient
            ambient.light?.intensity = 550
            room.rootNode.addChildNode(ambient)
            let key = SCNNode()
            key.light = SCNLight()
            key.light?.type = .directional
            key.light?.intensity = 750
            key.eulerAngles = SCNVector3(-1.0, 0.6, 0)
            room.rootNode.addChildNode(key)

            let camera = SCNNode()
            camera.camera = SCNCamera()
            camera.camera?.zNear = 0.05
            camera.camera?.zFar = 200
            camera.camera?.fieldOfView = fieldOfView
            let previous = view.pointOfView
            let previousTarget = view.defaultCameraController.target
            if keepingCamera, let previous {
                camera.simdTransform = previous.simdWorldTransform
                if let fieldOfView = previous.camera?.fieldOfView { camera.camera?.fieldOfView = fieldOfView }
            } else {
                frame(room, with: camera, in: view)
            }
            let target = keepingCamera && previous != nil ? previousTarget : view.defaultCameraController.target
            room.rootNode.addChildNode(camera)
            view.scene = room
            view.pointOfView = camera
            view.defaultCameraController.target = target
        }

        /// Points `camera` at the middle of `room` from the three-quarter view, which drags then circle.
        static func frame(_ room: SCNScene, with camera: SCNNode, in view: SCNView) {
            let (low, high) = room.rootNode.boundingBox
            let center = SCNVector3((low.x + high.x) / 2, 0, (low.z + high.z) / 2)
            camera.position = threeQuarterPosition(low: low, high: high)
            camera.look(at: center)
            // A pinch may have changed it.
            camera.camera?.fieldOfView = fieldOfView
            view.defaultCameraController.target = center
        }

        /// The camera's field of view as the room is first framed, in degrees.
        static let fieldOfView: CGFloat = 40

        /// A three-quarter view from above: off the room's +x and +z corner, looking into the room from twice its
        /// height, far enough that the whole room shows.
        static func threeQuarterPosition(low: SCNVector3, high: SCNVector3) -> SCNVector3 {
            let width = Double(high.x - low.x)
            let depth = Double(high.z - low.z)
            let reach = max(width, depth, 1)
            let center = (x: Double(low.x + high.x) / 2, z: Double(low.z + high.z) / 2)
            let distance = reach * 1.45
            return SCNVector3(
                CGFloat(center.x + distance * 0.55), CGFloat(Double(high.y) + reach * 1.15),
                CGFloat(center.z + distance * 0.85))
        }
    }

    /// A scene handed from the loading task to the main actor, which alone touches it after.
    private struct LoadedScene: @unchecked Sendable {
        let scene: SCNScene?
    }
#endif
