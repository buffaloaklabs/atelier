import AtelierPhoneKit
import RealityKit
import SwiftUI

/// The room in 3D (decision 1469): the exported scene, drawn by RealityKit, with a camera the fingers move.
struct Room3DPane: View {
    let model: PhoneModel
    @State private var root = Entity()
    @State private var camera = PerspectiveCamera()
    @State private var view = RoomCamera()
    @State private var shown: RoomScene?
    /// Each of the scene's walls, in the room's order, with what covers its windows.
    @State private var walls: [[Entity]] = []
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
                guard let orbit = view.orbit else { return }
                camera.look(at: orbit.target, from: orbit.position, relativeTo: nil)
                guard let shown else { return }
                for (wall, isOutside) in zip(walls, orbit.isOutside(wallsOf: shown.room)) {
                    for part in wall { part.isEnabled = !isOutside }
                }
            }
            .overlay {
                TouchSurface { touch in
                    switch touch {
                    case .drag(let by): view.move { $0.orbit(x: by.x, y: by.y) }
                    case .twoFingerDrag(let by):
                        view.move { $0.pan(x: by.x, y: by.y, viewHeight: geometry.size.height) }
                    case .pinch(let scale, _): view.move { $0.zoom(by: scale) }
                    case .doubleTap: view.frame()
                    }
                }
            }
            .task(id: model.scene) { await load(model.scene) }
            .onChange(of: geometry.size, initial: true) { _, size in
                view.resize(aspect: size.width / max(size.height, 1))
            }
        }
        .background(Color(.secondarySystemBackground))
        .accessibilityElement()
        .accessibilityLabel(model.open.map { "\($0.name) in 3D" } ?? "The room in 3D")
        .accessibilityValue(model.open?.spokenSummary ?? "")
        .reachable(
            zoom: { closer in
                view.move { $0.zoom(by: closer ? PlanZoom.stepScale : 1 / PlanZoom.stepScale) }
            },
            fit: { view.frame() }
        )
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: view.move { $0.step(right: true) }
            case .decrement: view.move { $0.step(right: false) }
            @unknown default: break
            }
        }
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
        problem = nil
        if let shown, shown.key != scene?.key {
            // Another layout, or one still being made: the models of the one before go first, so that both are never in
            // memory and neither stands under the other's name (decision 1629).
            root.children.removeAll()
            walls = []
            self.shown = nil
            view.clear()
        }
        guard let scene else { return }
        do {
            let room = try await Entity(contentsOf: scene.file)
            guard !Task.isCancelled else { return }
            root.children.removeAll()
            root.addChild(room)
            let shell = room.findEntity(named: "Walls")
            let coverings = room.findEntity(named: "Coverings")
            walls = zip(scene.wallNames, scene.coveringNames).map { name, covers in
                [shell?.findEntity(named: name)].compactMap { $0 }
                    + covers.compactMap { coverings?.findEntity(named: $0) }
            }
            // An edit to the layout keeps the camera where the person put it.
            view.show(scene.room)
            shown = scene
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
            } else if shown?.awaitsModels == true {
                message("Some furniture is shown as boxes until its models arrive from iCloud.", isWorking: false)
            }
        }
    }

    /// Over the scene already drawn, a pill at the bottom; before the first, the middle of the view.
    private func message(_ words: String, isWorking: Bool = true) -> some View {
        HStack(spacing: 10) {
            if isWorking { ProgressView() }
            Text(words).font(.callout).monospacedDigit()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
        .accessibilityElement(children: .combine)
        .frame(maxHeight: .infinity, alignment: shown == nil ? .center : .bottom)
        .padding(.horizontal, 16)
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
