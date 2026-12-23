import AtelierPhoneKit
import RealityKit
import SwiftUI

/// The room in 3D (decision 1469): the exported scene, drawn by RealityKit, with a camera the fingers move.
struct Room3DPane: View {
    let model: PhoneModel
    @State private var root = Entity()
    @State private var camera = PerspectiveCamera()
    @State private var orbit: OrbitCamera?
    /// Whether fingers have moved the camera, which then stays where they put it when the view changes size.
    @State private var isMoved = false
    @State private var aspect = 1.0
    @State private var shown: RoomScene?
    /// The scene's walls, in the room's order.
    @State private var walls: [Entity?] = []
    @State private var problem: String?
    @State private var showsNotes = false

    var body: some View {
        GeometryReader { geometry in
            RealityView { content in
                content.camera = .virtual
                camera.camera.fieldOfViewInDegrees = Float(OrbitCamera.fieldOfView)
                camera.camera.fieldOfViewOrientation = .vertical
                camera.camera.near = 0.05
                content.add(camera)
                content.add(root)
                for light in Self.lights() { content.add(light) }
            } update: { _ in
                guard let orbit else { return }
                camera.look(at: orbit.target, from: orbit.position, relativeTo: nil)
                guard let shown else { return }
                for (wall, isOutside) in zip(walls, orbit.isOutside(wallsOf: shown.room)) {
                    wall?.isEnabled = !isOutside
                }
            }
            .overlay {
                TouchSurface { touch in
                    isMoved = touch != .doubleTap
                    switch touch {
                    case .drag(let by): orbit?.orbit(x: by.x, y: by.y)
                    case .twoFingerDrag(let by):
                        orbit?.pan(x: by.x, y: by.y, viewHeight: geometry.size.height)
                    case .pinch(let scale, _): orbit?.zoom(by: scale)
                    case .doubleTap:
                        if let shown { orbit = OrbitCamera(framing: shown.room, aspect: aspect) }
                    }
                }
            }
            .task(id: model.scene) { await load(model.scene) }
            .onChange(of: geometry.size, initial: true) { _, size in
                aspect = size.width / max(size.height, 1)
                if let shown, !isMoved { orbit = OrbitCamera(framing: shown.room, aspect: aspect) }
            }
        }
        .background(Color(.secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("The room in 3D")
        .overlay { status }
        .overlay(alignment: .topTrailing) { notes }
    }

    private static func lights() -> [Entity] {
        let key = DirectionalLight()
        key.light.intensity = 1300
        key.look(at: .zero, from: [2, 5, 3], relativeTo: nil)
        let fill = DirectionalLight()
        fill.light.intensity = 400
        fill.look(at: .zero, from: [-3, 4, -2], relativeTo: nil)
        return [key, fill]
    }

    private func load(_ scene: RoomScene?) async {
        guard let scene else { return }
        if let shown, shown.key != scene.key {
            // Another layout: the models of the one before go first, so that both are never in memory.
            root.children.removeAll()
            walls = []
            self.shown = nil
            orbit = nil
            isMoved = false
        }
        do {
            let room = try await Entity(contentsOf: scene.file)
            guard !Task.isCancelled else { return }
            root.children.removeAll()
            root.addChild(room)
            let shell = room.findEntity(named: "Walls")
            walls = scene.wallNames.map { shell?.findEntity(named: $0) }
            // An edit to the layout keeps the camera where the person put it.
            if orbit == nil { orbit = OrbitCamera(framing: scene.room, aspect: aspect) }
            shown = scene
            problem = nil
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    @ViewBuilder private var status: some View {
        switch model.scene3D {
        case .fetching(let done, let total):
            message("Getting furniture from iCloud: \(done) of \(total)…")
        case .drawing:
            message("Drawing the room…")
        case .failed(let reason):
            ContentUnavailableView(
                "The Room Can’t Be Drawn", systemImage: "exclamationmark.triangle", description: Text(reason))
        case .ready, .none:
            if let problem {
                ContentUnavailableView(
                    "The Room Can’t Be Drawn", systemImage: "exclamationmark.triangle", description: Text(problem))
            } else if shown == nil {
                message("Drawing the room…")
            }
        }
    }

    /// Over the scene already drawn, a pill at the bottom; before the first, the middle of the view.
    private func message(_ words: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(words).font(.callout).monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: .capsule)
        .frame(maxHeight: .infinity, alignment: shown == nil ? .center : .bottom)
        .padding(.bottom, 12)
        .allowsHitTesting(false)
    }

    @ViewBuilder private var notes: some View {
        if let notes = shown?.notes, !notes.isEmpty {
            Button("What Is Drawn Plainly", systemImage: "info.circle") { showsNotes = true }
                .labelStyle(.iconOnly)
                .font(.title3)
                .padding(14)
                .popover(isPresented: $showsNotes) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(notes, id: \.self) { Text($0) }
                        }
                        .font(.callout)
                        .padding()
                    }
                    .frame(idealWidth: 320)
                    .presentationCompactAdaptation(.popover)
                }
        }
    }
}
