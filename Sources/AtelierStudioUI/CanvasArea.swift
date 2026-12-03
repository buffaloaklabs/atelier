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
                        PlanCanvas(scene: scene, drag: model.canvasDrag)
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

        /// A view point in room meters, through `PlanPainter.scenePoint` and the scene's frame.
        private func roomPoint(_ location: CGPoint, scene: PlanScene, size: CGSize) -> Vec2? {
            guard let frame = scene.frame else { return nil }
            let painter = PlanPainter(scene: scene, detail: .full, theme: .light, drag: nil)
            let point = painter.scenePoint(
                viewX: location.x, viewY: location.y, size: size, zoom: 1, pan: .zero)
            return frame.roomPoint(point)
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

    /// The selected item's outline in the accent color, over the plan, moved with a drag.
    private struct SelectionOutline: View {
        let model: StudioModel
        let scene: PlanScene

        var body: some View {
            Canvas { context, size in
                guard let id = model.selectedItemID, let item = model.displayedLayout?.item(id),
                    let frame = scene.frame
                else { return }
                let painter = PlanPainter(scene: scene, detail: .full, theme: .light, drag: nil)
                let viewport = painter.viewport(size: size, zoom: 1, pan: .zero)
                let region = painter.region
                let points = item.footprint.corners.map { corner -> CGPoint in
                    let scenePoint = frame.scenePoint(corner)
                    let view = viewport.viewPoint(
                        PlanScene.Point(x: scenePoint.x - region.minX, y: scenePoint.y - region.minY))
                    return CGPoint(x: view.x, y: view.y)
                }
                var path = Path()
                path.addLines(points)
                path.closeSubpath()
                context.stroke(path, with: .color(.accentColor), lineWidth: 2)
            }
        }
    }
#endif
