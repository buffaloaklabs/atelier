#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The edited plan, and the reference plan beside it when one is chosen. Both are the same room drawn with the same
    /// options in panes of the same size, each fitted to the part of the plan both draw (`StudioModel.canvasRegion`,
    /// decision 298), so they share a scale. The edited plan takes clicks, drags and keys.
    struct CanvasArea: View {
        @Bindable var model: StudioModel

        var body: some View {
            HStack(spacing: 0) {
                if let active = model.activeVariant {
                    VStack(spacing: 0) {
                        PaneTitle(title: active, caption: "Editing")
                        EditablePlan(model: model)
                    }
                }
                if let reference = model.referenceVariant {
                    Divider()
                    VStack(spacing: 0) {
                        PaneTitle(title: reference, caption: "Reference")
                        if let scene = model.planScene(for: reference) {
                            PlanCanvas(scene: scene, region: model.canvasRegion)
                        } else {
                            Color(nsColor: .textBackgroundColor)
                        }
                    }
                }
            }
        }
    }

    /// A plan pane's title bar. A long layout name is cut in the middle, with the whole name as help, so it never
    /// pushes the caption out or widens the pane (decision 299).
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
                    Text(title)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(title)
                    Spacer(minLength: 4)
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
        @FocusState private var focused: Bool
        @State private var escapeWatch = EscapeWatch()
        /// True while a drag gesture is under way. SwiftUI resets it when the gesture ends or is canceled, even when it
        /// cancels without calling `onEnded`, so the Escape watch stops either way.
        @GestureState private var isGesturing = false

        var body: some View {
            GeometryReader { geometry in
                if let scene = model.displayedScene {
                    ZStack {
                        PlanCanvas(
                            scene: scene, zoom: PlanMapping.zoom, pan: PlanMapping.pan, drag: model.canvasDrag,
                            region: model.canvasRegion)
                        SelectionOutline(model: model, scene: scene)
                            .allowsHitTesting(false)
                        if let kind = model.pendingMountedKind {
                            VStack {
                                HStack(spacing: 8) {
                                    Text(
                                        "Click where the \(InspectorText.kind(kind).lowercased()) goes. Escape cancels."
                                    )
                                    .font(.callout)
                                    // A button with Escape as its shortcut, so Escape cancels wherever the focus is,
                                    // straight after the Add Item menu too (the review's M11).
                                    Button("Cancel") { model.cancelAdding() }
                                        .keyboardShortcut(.cancelAction)
                                        .controlSize(.small)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(.regularMaterial, in: Capsule())
                                .padding(.top, 8)
                                Spacer()
                            }
                        }
                    }
                    .onContinuousHover { phase in
                        if case .active = phase, model.pendingMountedKind != nil { NSCursor.crosshair.set() }
                    }
                    .contentShape(Rectangle())
                    .gesture(dragGesture(scene: scene, size: geometry.size))
                    .simultaneousGesture(
                        SpatialTapGesture().onEnded { tap in
                            focused = true
                            if let point = roomPoint(tap.location, scene: scene, size: geometry.size) {
                                if model.pendingMountedKind != nil {
                                    Task { await model.placePending(at: point) }
                                } else {
                                    model.select(at: point)
                                }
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
            .onDisappear { escapeWatch.stop() }
            .onChange(of: isGesturing) { _, gesturing in
                if !gesturing { escapeWatch.stop() }
            }
        }

        private func dragGesture(scene: PlanScene, size: CGSize) -> some Gesture {
            // The model keeps the gesture's state (`CanvasGestureState`), so Escape cancels the rest of the gesture.
            DragGesture(minimumDistance: 2)
                .updating($isGesturing) { _, gesturing, _ in gesturing = true }
                .onChanged { value in
                    guard let point = roomPoint(value.location, scene: scene, size: size) else { return }
                    let gesture = Vec2(x: value.startLocation.x, z: value.startLocation.y)
                    let start = roomPoint(value.startLocation, scene: scene, size: size)
                    if model.gestureMoved(gesture, from: start, to: point) {
                        focused = true
                        // Key events do not reach the app while AppKit tracks the drag, so Escape is watched apart.
                        escapeWatch.start { _ = model.escapePressed() }
                    }
                }
                .onEnded { _ in
                    escapeWatch.stop()
                    model.gestureEnded()
                }
        }

        private func roomPoint(_ location: CGPoint, scene: PlanScene, size: CGSize) -> Vec2? {
            PlanMapping(scene: scene, size: size, region: model.canvasRegion).roomPoint(location)
        }

        private func handle(_ press: KeyPress) -> KeyPress.Result {
            let shift = press.modifiers.contains(.shift)
            let step = shift ? Length.metersPerFoot : Length.metersPerInch
            switch press.key {
            case .escape:
                return model.escapePressed() ? .handled : .ignored
            case .upArrow: return nudge(Vec2(x: 0, z: -step))
            case .downArrow: return nudge(Vec2(x: 0, z: step))
            case .leftArrow: return nudge(Vec2(x: -step, z: 0))
            case .rightArrow: return nudge(Vec2(x: step, z: 0))
            case _ where CanvasKeys.removes(key: press.key, characters: press.characters):
                guard model.canRemoveSelection else { return .ignored }
                Task { await model.removeSelected() }
                return .handled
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

    /// The keys the canvas reads that SwiftUI's names miss.
    enum CanvasKeys {
        /// Whether a key press removes the selection: the Mac's Delete key, which sends DEL (U+007F) rather than
        /// SwiftUI's `.delete` (backspace, U+0008), and Forward Delete.
        static func removes(key: KeyEquivalent, characters: String) -> Bool {
            let delete: Set<Character> = [
                "\u{7F}", KeyEquivalent.delete.character, KeyEquivalent.deleteForward.character,
            ]
            return delete.contains(key.character)
                || characters.count == 1 && characters.first.map(delete.contains) == true
        }
    }

    /// Watches Escape during a drag on the canvas (decision 267). While AppKit tracks the mouse in its own loop, key
    /// events reach neither `onKeyPress` nor an `NSEvent` local monitor, and the main run loop runs in its event-tracking
    /// mode; so a timer scheduled for the common modes reads Escape's state (`CGEventSource.keyState`) 100 times a
    /// second, and `KeyPressEdge` turns the readings into presses.
    @MainActor
    final class EscapeWatch {
        /// Escape's virtual key code.
        static let escapeKeyCode: CGKeyCode = 53
        /// How often Escape is read: a press lasts tens of milliseconds, so every 10 ms catches one.
        static let interval: TimeInterval = 0.01

        private var timer: Timer?

        /// Starts watching, replacing any watch under way; `pressed` runs on each press.
        func start(pressed: @escaping @MainActor () -> Void) {
            stop()
            var edge = KeyPressEdge(isDown: EscapeWatch.isEscapeDown)
            let timer = Timer(timeInterval: EscapeWatch.interval, repeats: true) { _ in
                MainActor.assumeIsolated {
                    if edge.sample(isDown: EscapeWatch.isEscapeDown) { pressed() }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }

        func stop() {
            timer?.invalidate()
            timer = nil
        }

        private static var isEscapeDown: Bool {
            CGEventSource.keyState(.combinedSessionState, key: escapeKeyCode)
        }
    }

    /// The one mapping between the edited plan's view points and room meters, at the canvas's zoom and pan and over
    /// the region fitted to the pane, which the drawing, hit-testing and the selection outline share.
    struct PlanMapping {
        /// The canvas fits `region` to the pane (decision 298); a zoom and pan of the person's own come later.
        static let zoom = 1.0
        static let pan = CGSize.zero

        let scene: PlanScene
        let size: CGSize
        var region: PlanScene.Rect? = nil

        private var painter: PlanPainter {
            PlanPainter(scene: scene, detail: .full, theme: .light, drag: nil, fitted: region)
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
                let mapping = PlanMapping(scene: scene, size: size, region: model.canvasRegion)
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
