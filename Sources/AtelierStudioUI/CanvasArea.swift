#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The edited plan, and the reference plan beside it when one is chosen. Both are the same room drawn with the same
    /// options in panes of the same size, so they share a scale. The edited plan takes clicks, drags and keys.
    struct CanvasArea: View {
        @Bindable var model: StudioModel

        var body: some View {
            HStack(spacing: 0) {
                if let active = model.activeVariant {
                    VStack(spacing: 0) {
                        PaneTitle(title: active, caption: model.referenceVariant == nil ? nil : "Editing")
                        EditablePlan(model: model)
                    }
                }
                if let reference = model.referenceVariant {
                    Divider()
                    VStack(spacing: 0) {
                        PaneTitle(title: reference, caption: "Reference")
                        if let scene = model.planScene(for: reference) {
                            PlanCanvas(scene: scene)
                        } else {
                            Color(nsColor: .textBackgroundColor)
                        }
                    }
                }
            }
        }
    }

    /// A plan pane's title bar.
    struct PaneTitle: View {
        let title: String
        let caption: String?

        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    if let caption {
                        Text(caption.uppercased())
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Text(title).font(.callout.weight(.medium))
                    Spacer()
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(.bar)
                Divider()
            }
        }
    }

    /// The edited plan: a click selects the item under it, a drag moves it with live checks, and the keys edit the
    /// selection (Delete removes, R and Shift-R turn, the arrows move 1″ or with Shift 1′, Escape cancels a drag).
    private struct EditablePlan: View {
        @Bindable var model: StudioModel
        @State private var dragging = false
        @FocusState private var focused: Bool

        var body: some View {
            GeometryReader { geometry in
                if let scene = model.displayedScene {
                    ZStack {
                        PlanCanvas(scene: scene, zoom: PlanMapping.zoom, pan: PlanMapping.pan, drag: model.canvasDrag)
                        SelectionOutline(model: model, scene: scene)
                            .allowsHitTesting(false)
                    }
                    .contentShape(Rectangle())
                    .gesture(dragGesture(scene: scene, size: geometry.size))
                    .simultaneousGesture(
                        SpatialTapGesture().onEnded { tap in
                            focused = true
                            if let point = roomPoint(tap.location, scene: scene, size: geometry.size) {
                                model.select(at: point)
                            }
                        })
                } else {
                    Color(nsColor: .textBackgroundColor)
                }
            }
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(action: handle)
        }

        private func dragGesture(scene: PlanScene, size: CGSize) -> some Gesture {
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    guard let point = roomPoint(value.location, scene: scene, size: size) else { return }
                    if !dragging {
                        dragging = true
                        focused = true
                        guard let start = roomPoint(value.startLocation, scene: scene, size: size),
                            let layout = model.displayedLayout, let id = ItemHitTest.item(at: start, in: layout)
                        else { return }
                        model.beginDrag(itemID: id, at: start)
                    }
                    model.drag(to: point)
                }
                .onEnded { _ in
                    dragging = false
                    Task { await model.endDrag() }
                }
        }

        private func roomPoint(_ location: CGPoint, scene: PlanScene, size: CGSize) -> Vec2? {
            PlanMapping(scene: scene, size: size).roomPoint(location)
        }

        private func handle(_ press: KeyPress) -> KeyPress.Result {
            let shift = press.modifiers.contains(.shift)
            let step = shift ? Length.metersPerFoot : Length.metersPerInch
            switch press.key {
            case .escape:
                guard model.isDragging else { return .ignored }
                model.cancelDrag()
                dragging = false
                return .handled
            case .delete, .deleteForward:
                guard model.selectedItemID != nil else { return .ignored }
                Task { await model.removeSelected() }
                return .handled
            case .upArrow: return nudge(Vec2(x: 0, z: -step))
            case .downArrow: return nudge(Vec2(x: 0, z: step))
            case .leftArrow: return nudge(Vec2(x: -step, z: 0))
            case .rightArrow: return nudge(Vec2(x: step, z: 0))
            default:
                guard press.characters.lowercased() == "r", model.selectedItemID != nil,
                    !press.modifiers.contains(.command)
                else { return .ignored }
                Task { await model.rotateSelected(counterclockwise: !shift) }
                return .handled
            }
        }

        private func nudge(_ offset: Vec2) -> KeyPress.Result {
            guard model.selectedItemID != nil, !model.isDragging else { return .ignored }
            Task { await model.nudgeSelected(by: offset) }
            return .handled
        }
    }

    /// The one mapping between the edited plan's view points and room meters, at the canvas's zoom and pan, which the
    /// drawing, hit-testing and the selection outline share.
    struct PlanMapping {
        /// The canvas draws the whole plan fitted; zoom and pan come later.
        static let zoom = 1.0
        static let pan = CGSize.zero

        let scene: PlanScene
        let size: CGSize

        private var painter: PlanPainter {
            PlanPainter(scene: scene, detail: .full, theme: .light, drag: nil)
        }

        /// A view point in room meters, through `PlanPainter.scenePoint` and the scene's frame.
        func roomPoint(_ location: CGPoint) -> Vec2? {
            guard let frame = scene.frame else { return nil }
            let point = painter.scenePoint(
                viewX: location.x, viewY: location.y, size: size, zoom: PlanMapping.zoom, pan: PlanMapping.pan)
            return frame.roomPoint(point)
        }

        /// A room point's view point.
        func viewPoint(_ roomPoint: Vec2) -> CGPoint? {
            guard let frame = scene.frame else { return nil }
            let painter = painter
            let region = painter.region
            let scenePoint = frame.scenePoint(roomPoint)
            let view = painter.viewport(size: size, zoom: PlanMapping.zoom, pan: PlanMapping.pan).viewPoint(
                PlanScene.Point(x: scenePoint.x - region.minX, y: scenePoint.y - region.minY))
            return CGPoint(x: view.x, y: view.y)
        }
    }

    /// The selected item's outline in the accent color, over the plan, moved with a drag.
    private struct SelectionOutline: View {
        let model: StudioModel
        let scene: PlanScene

        var body: some View {
            Canvas { context, size in
                guard let id = model.selectedItemID, let item = model.displayedLayout?.item(id) else { return }
                let mapping = PlanMapping(scene: scene, size: size)
                let points = item.footprint.corners.compactMap(mapping.viewPoint)
                guard points.count == 4 else { return }
                var path = Path()
                path.addLines(points)
                path.closeSubpath()
                context.stroke(path, with: .color(.accentColor), lineWidth: 2)
            }
        }
    }
#endif
