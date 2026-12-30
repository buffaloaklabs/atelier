#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The edited plan, and beside it the designer conversation's proposal shown (decision 1214), else the reference
    /// plan when one is chosen. Both are the same room drawn with the same options in panes of the same size, each
    /// fitted to the part of the plan both draw (`StudioModel.canvasRegion`, decision 298), so they share a scale. The
    /// edited plan takes clicks, drags and keys.
    struct CanvasArea: View {
        @Bindable var model: StudioModel
        @Environment(\.studioColors) private var colors
        /// The area's width, 0 until it is laid out.
        @State private var width: CGFloat = 0

        /// The narrowest plan worth drawing beside Products: narrower, its labels are not legible (decision 2125).
        static let narrowestPlan: CGFloat = 180

        /// Whether an area `width` wide holds the plan beside Products, or Products alone.
        static func fitsPlanBesideProducts(_ width: CGFloat) -> Bool {
            width == 0 || width >= ProductsView.width.minimum + 1 + narrowestPlan
        }

        var body: some View {
            let hidesPlan = model.products != nil && !CanvasArea.fitsPlanBesideProducts(width)
            HStack(spacing: 0) {
                if let active = model.activeVariant, !hidesPlan {
                    EditablePlan(model: model)
                        .overlay(alignment: .topLeading) {
                            PaneTitle(title: model.layoutName(active), caption: "Editing").padding(14)
                        }
                }
                if let products = model.products {
                    // Products stands where the reference does; the plan beside it stays the edited one (decision
                    // 1233).
                    if !hidesPlan { Rectangle().fill(colors.border).frame(width: 1) }
                    ProductsView(model: model, state: products)
                        .frame(
                            minWidth: ProductsView.width.minimum,
                            maxWidth: hidesPlan ? .infinity : ProductsView.width.maximum)
                } else if let reference = model.canvasReference {
                    Rectangle().fill(colors.border).frame(width: 1)
                    Group {
                        if let scene = model.referenceScene {
                            GeometryReader { geometry in
                                PlanCanvas(scene: scene, region: model.canvasRegion)
                                    .accessibilityElement()
                                    .accessibilityLabel("Plan of \(model.selectedRoomName), beside the one edited")
                                    .overlay(alignment: .bottomTrailing) {
                                        ScaleNote(scene: scene, region: model.canvasRegion, size: geometry.size)
                                    }
                            }
                        } else {
                            Color(nsColor: .textBackgroundColor)
                        }
                    }
                    .overlay(alignment: .topLeading) {
                        switch reference {
                        case .variant(let id):
                            PaneTitle(title: model.layoutName(id), caption: "Reference").padding(14)
                        case .proposal(let proposal):
                            // Its card and the inspector carry the title; here it would cover the plan's dimensions.
                            PaneTitle(title: "Proposal", caption: nil, help: proposal.title).padding(14)
                        case .changes: PaneTitle(title: "From Vision Pro", caption: nil).padding(14)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
            .onChange(of: hidesPlan, initial: true) { model.planHidden(hidesPlan) }
            .onDisappear { model.planHidden(false) }
        }
    }

    /// A plan pane's caption, a pill over its top-left corner (decision 413). A long layout name is cut in the middle,
    /// with the whole name as help, so it never pushes the caption out or widens the pane (decision 299).
    struct PaneTitle: View {
        let title: String
        let caption: String?
        /// The help over the pill; the title when absent.
        var help: String?
        @Environment(\.studioColors) private var colors

        var body: some View {
            CanvasPill {
                HStack(spacing: 6) {
                    if let caption {
                        Text(caption.uppercased())
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.42)
                            .foregroundStyle(colors.secondaryText)
                    }
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(colors.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(help ?? title)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The grid's scale as a pill in a plan's bottom-right corner (decision 413): "1 dot = 1 ft", "1 plus = 4 ft" when
    /// the dots are thinned out, nothing when the grid is not drawn.
    struct ScaleNote: View {
        let scene: PlanScene
        let region: PlanScene.Rect?
        let size: CGSize
        @Environment(\.studioColors) private var colors

        static func text(_ marks: BlueprintGrid.Marks?) -> String? {
            if marks == .dotsAndPluses { return "1 dot = 1 ft" }
            if marks == .plusesOnly { return "1 plus = 4 ft" }
            return nil
        }

        var body: some View {
            let painter = PlanPainter(scene: scene, detail: .full, theme: colors.plan, drag: nil, fitted: region)
            let viewport = painter.viewport(size: size, zoom: 1, pan: .zero)
            if let text = ScaleNote.text(painter.grid(size: size, viewport: viewport)?.marks) {
                CanvasPill {
                    Text(text)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(colors.secondaryText)
                }
                .padding(14)
                .allowsHitTesting(false)
            }
        }
    }

    /// The edited plan: a click selects the item under it, a drag moves it with live checks, and the keys edit the
    /// selection (Delete removes, R and Shift-R turn, the arrows move 1″ or with Shift 1′, Escape cancels a drag).
    private struct EditablePlan: View {
        @Bindable var model: StudioModel
        @Environment(\.studioColors) private var colors
        @FocusState private var focused: Bool
        /// Whether a click or drag gave the plan its focus, which then needs no ring (decision 1702).
        @State private var focusedByPointer = false
        @State private var escapeWatch = EscapeWatch()
        /// The item under the pointer, which a right-click's menu is about (decision 1836).
        @State private var hoveredItemID: String?
        /// True while a drag gesture is under way. SwiftUI resets it when the gesture ends or is canceled, even when it
        /// cancels without calling `onEnded`, so the Escape watch stops either way.
        @GestureState private var isGesturing = false

        var body: some View {
            GeometryReader { geometry in
                if let scene = model.displayedScene {
                    ZStack {
                        PlanCanvas(
                            scene: scene, zoom: PlanMapping.zoom, pan: PlanMapping.pan, drag: model.canvasDrag,
                            region: model.canvasRegion, selectedItemIDs: Set(model.selection.itemIDs),
                            rugImages: model.canvasRugImages()
                        )
                        .spokenPlan(
                            model,
                            mapping: PlanMapping(scene: scene, size: geometry.size, region: model.canvasRegion))
                        ScaleNote(scene: scene, region: model.canvasRegion, size: geometry.size)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        // The finish sheet's selected wall, drawn over the plan, never by the renderer (decision 768).
                        if let id = model.highlightedWallID, let wall = model.session?.room.room.wall(id) {
                            WallHighlight(
                                wall: wall,
                                mapping: PlanMapping(scene: scene, size: geometry.size, region: model.canvasRegion))
                        }
                        // The features the built-ins' sheet reaches (decision 1377).
                        FeatureHighlight(
                            features: model.highlightedFeatures, scene: scene,
                            mapping: PlanMapping(scene: scene, size: geometry.size, region: model.canvasRegion))
                        // What the closet sheet's fields describe, over the plan too (decision 1440).
                        if let sheet = model.closetSheet, sheet.slug == model.selectedRoom {
                            ClosetPreview(
                                closet: sheet.preview, door: sheet.previewDoor, room: sheet.room,
                                mapping: PlanMapping(scene: scene, size: geometry.size, region: model.canvasRegion))
                        }
                        IgnoredTags(
                            itemIDs: model.ignoredTagItemIDs, layout: model.session?.layout,
                            mapping: PlanMapping(scene: scene, size: geometry.size, region: model.canvasRegion))
                        if let hover = model.pieceDropHover {
                            PieceDropOverlay(
                                hover: hover,
                                mapping: PlanMapping(scene: scene, size: geometry.size, region: model.canvasRegion))
                        }
                        if let rectangle = model.selectionRectangle {
                            SelectionRectangleOverlay(
                                rectangle: rectangle,
                                mapping: PlanMapping(scene: scene, size: geometry.size, region: model.canvasRegion))
                        }
                        // What a drag with Option held stands its item on (decision 1834).
                        if let hover = model.standingHover {
                            StandingOverlay(
                                support: model.standingOutline,
                                message: model.itemNames.naming(hover.message),
                                mapping: PlanMapping(scene: scene, size: geometry.size, region: model.canvasRegion))
                        }
                        if let finding = model.findingRoom {
                            VStack {
                                CanvasPill {
                                    HStack(spacing: 8) {
                                        ProgressView().controlSize(.small)
                                        Text("Finding room for \(finding.pieceName)…").font(.callout)
                                        // Escape cancels wherever the focus is, as the mounted add's hint does.
                                        Button("Cancel") { model.cancelFindingRoom() }
                                            .keyboardShortcut(.cancelAction)
                                            .controlSize(.small)
                                    }
                                }
                                .padding(.top, 14)
                                Spacer()
                            }
                        }
                        if let kind = model.pendingMountedKind {
                            VStack {
                                CanvasPill {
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
                                }
                                .padding(.top, 14)
                                Spacer()
                            }
                        }
                    }
                    // A piece dragged from the sidebar (decision 490).
                    .onDrop(
                        of: [PieceDrag.type],
                        delegate: PieceDropDelegate(
                            model: model,
                            mapping: PlanMapping(scene: scene, size: geometry.size, region: model.canvasRegion))
                    )
                    .onContinuousHover { phase in
                        if case .active = phase, model.pendingMountedKind != nil { NSCursor.crosshair.set() }
                        var hovered: String?
                        if case .active(let location) = phase, !model.isDragging, let layout = model.displayedLayout,
                            let point = roomPoint(location, scene: scene, size: geometry.size)
                        {
                            hovered = ItemHitTest.item(at: point, in: layout)
                        }
                        if hovered != hoveredItemID { hoveredItemID = hovered }
                    }
                    .contextMenu {
                        if let id = hoveredItemID, let menu = model.standingMenu(for: id) {
                            Section("Stand \(id) on") { StandingMenuItems(model: model, menu: menu) }
                        }
                    }
                    .contentShape(Rectangle())
                    // The plans' text keeps one size on screen: the model rebuilds them at a new text scale when this
                    // pane's fitted scale, over the region at a text scale of 1, moves far enough (decision 420).
                    .onChange(
                        of: PlanMapping(scene: scene, size: geometry.size, region: model.baseCanvasRegion)
                            .viewportScale,
                        initial: true
                    ) { _, scale in
                        model.canvasFitted(viewportScale: scale)
                    }
                    // Another room or other layouts can crowd the plan differently, so the text scale is chosen again.
                    .onChange(of: model.shownPlanKeys) {
                        model.canvasFitted(
                            viewportScale: PlanMapping(
                                scene: scene, size: geometry.size, region: model.baseCanvasRegion
                            ).viewportScale)
                    }
                    .gesture(dragGesture(scene: scene, size: geometry.size))
                    .simultaneousGesture(
                        SpatialTapGesture().onEnded { tap in
                            focusedByPointer = true
                            focused = true
                            if let point = roomPoint(tap.location, scene: scene, size: geometry.size) {
                                if model.pendingMountedKind != nil {
                                    Task { await model.placePending(at: point) }
                                } else {
                                    model.select(
                                        at: point, extending: CanvasKeys.extendsSelection(NSEvent.modifierFlags))
                                }
                            }
                        }
                    )
                    // A double-click opens the item's piece, or the picker for it (decision 833). Its first click
                    // has selected the item through the tap above; the drag needs 2 points of travel, so the clicks
                    // move nothing.
                    .simultaneousGesture(
                        SpatialTapGesture(count: 2).onEnded { tap in
                            if let point = roomPoint(tap.location, scene: scene, size: geometry.size) {
                                model.editPiece(at: point)
                            }
                        })
                } else {
                    Color(nsColor: .textBackgroundColor)
                }
            }
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .overlay {
                if focused, !focusedByPointer {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(colors.accent, lineWidth: 3)
                        .padding(2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            // An item chosen from the menu or added takes the keys (decisions 1700 and 1702).
            .onChange(of: model.canvasFocusCount) {
                focusedByPointer = model.canvasFocusIsByPointer
                focused = true
            }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { focusedByPointer = false }
            }
            .onKeyPress(action: handle)
            .onDisappear { escapeWatch.stop() }
            .onChange(of: isGesturing) { _, gesturing in
                if !gesturing {
                    escapeWatch.stop()
                    // SwiftUI may end a gesture without its end.
                    model.stopSelecting()
                }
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
                    let extending = CanvasKeys.extendsSelection(NSEvent.modifierFlags)
                    let standing = CanvasKeys.stands(NSEvent.modifierFlags)
                    if model.gestureMoved(gesture, from: start, to: point, extending: extending, standing: standing) {
                        focusedByPointer = true
                        focused = true
                        // Key events do not reach the app while AppKit tracks the drag, so Escape is watched apart.
                        escapeWatch.start {
                            _ = model.escapePressed()
                        } polled: {
                            model.setDragStanding(CanvasKeys.stands(NSEvent.modifierFlags))
                        }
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
                guard
                    CanvasKeys.rotates(
                        characters: press.characters,
                        ignoringModifiers: NSApp.currentEvent?.charactersIgnoringModifiers, modifiers: press.modifiers),
                    model.selectedItemID != nil
                else { return .ignored }
                // Option turns by 15° rather than to the next allowed yaw (decision 1398).
                let fine = press.modifiers.contains(.option)
                Task { await model.rotateSelected(counterclockwise: !shift, byFineStep: fine) }
                return .handled
            }
        }

        private func nudge(_ offset: Vec2) -> KeyPress.Result {
            guard !model.selection.isEmpty, !model.isDragging else { return .ignored }
            Task { await model.nudgeSelected(by: offset) }
            return .handled
        }
    }

    /// The rectangle a drag from empty floor draws (decision 1862).
    private struct SelectionRectangleOverlay: View {
        var rectangle: SelectionRectangle
        var mapping: PlanMapping
        @Environment(\.studioColors) private var colors

        var body: some View {
            if let corners = mapping.viewPoints([rectangle.minimum, rectangle.maximum]) {
                let frame = CGRect(
                    x: min(corners[0].x, corners[1].x), y: min(corners[0].y, corners[1].y),
                    width: abs(corners[1].x - corners[0].x), height: abs(corners[1].y - corners[0].y))
                Path(frame)
                    .fill(colors.accent.opacity(0.12))
                    .overlay { Path(frame).stroke(colors.accent, lineWidth: 1) }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    /// The keys the canvas reads that SwiftUI's names miss.
    enum CanvasKeys {
        /// Whether a click or drag adds to the selection rather than replacing it: Shift, or ⌘ as Finder has it
        /// (decision 620). Read from `NSEvent.modifierFlags` when the gesture ends or begins, since SwiftUI's tap and
        /// drag values carry no modifiers.
        static func extendsSelection(_ flags: NSEvent.ModifierFlags) -> Bool {
            flags.contains(.shift) || flags.contains(.command)
        }

        /// Whether a drag stands its item on the piece under the pointer: Option (decision 1834), which no other drag on
        /// the canvas or onto it reads.
        static func stands(_ flags: NSEvent.ModifierFlags) -> Bool { flags.contains(.option) }

        /// Whether a key press is R, the rotate key, with or without Shift and Option and no other modifier but Caps
        /// Lock, so Control-R and ⌘R are not. Option-R types "®" on a US keyboard, so the key is read from the event's
        /// characters without modifiers when there is one (decision 1398).
        static func rotates(characters: String, ignoringModifiers: String?, modifiers: EventModifiers = []) -> Bool {
            modifiers.subtracting([.shift, .option, .capsLock]).isEmpty
                && (ignoringModifiers ?? characters).lowercased() == "r"
        }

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

        /// Starts watching, replacing any watch under way; `pressed` runs on each press, and `polled` each time the keys
        /// are read, for a modifier pressed or let go with the pointer still (decision 1834).
        func start(pressed: @escaping @MainActor () -> Void, polled: @escaping @MainActor () -> Void = {}) {
            stop()
            var edge = KeyPressEdge(isDown: EscapeWatch.isEscapeDown)
            let timer = Timer(timeInterval: EscapeWatch.interval, repeats: true) { _ in
                MainActor.assumeIsolated {
                    if edge.sample(isDown: EscapeWatch.isEscapeDown) { pressed() }
                    polled()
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

        /// View points per scene unit: the scale the canvas draws at, text included (decision 420).
        var viewportScale: Double {
            painter.viewport(size: size, zoom: PlanMapping.zoom, pan: PlanMapping.pan).scale
        }

        /// A room point's view point.
        func viewPoint(_ roomPoint: Vec2) -> CGPoint? { viewPoints([roomPoint])?.first }

        /// Room points' view points, the painter and its viewport made once; `nil` for a scene without a frame.
        func viewPoints(_ roomPoints: [Vec2]) -> [CGPoint]? {
            guard let frame = scene.frame else { return nil }
            let painter = painter
            let region = painter.region
            let viewport = painter.viewport(size: size, zoom: PlanMapping.zoom, pan: PlanMapping.pan)
            return roomPoints.map { roomPoint in
                let scenePoint = frame.scenePoint(roomPoint)
                let view = viewport.viewPoint(
                    PlanScene.Point(x: scenePoint.x - region.minX, y: scenePoint.y - region.minY))
                return CGPoint(x: view.x, y: view.y)
            }
        }
    }

    /// A wall outlined in the accent over the plan: the wall whose row the finish sheet has selected (decision 768).
    struct WallHighlight: View {
        let wall: Wall
        let mapping: PlanMapping
        @Environment(\.studioColors) private var colors

        var body: some View {
            let points = [wall.start, wall.end].compactMap(mapping.viewPoint)
            Path { path in
                guard points.count == 2 else { return }
                path.addLines(points)
            }
            .stroke(colors.accent.opacity(0.85), style: StrokeStyle(lineWidth: 7, lineCap: .round))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Built-in features outlined in the accent over the plan, each as the plan draws it: dashed when it hangs overhead
    /// (decision 1377).
    struct FeatureHighlight: View {
        let features: [FixedFeature]
        let scene: PlanScene
        let mapping: PlanMapping
        @Environment(\.studioColors) private var colors

        var body: some View {
            ForEach(features, id: \.id) { feature in
                let isOverhead = Self.isDrawnOverhead(feature.id, in: scene)
                outline(feature).fill(colors.accent.opacity(isOverhead ? 0 : 0.2))
                outline(feature).stroke(
                    colors.accent.opacity(0.85),
                    style: StrokeStyle(lineWidth: 3, dash: Self.dash(isOverhead: isOverhead)))
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }

        /// Dashed over a feature the plan draws dashed.
        static func dash(isOverhead: Bool) -> [CGFloat] { isOverhead ? [6, 4] : [] }

        static func isDrawnOverhead(_ id: String, in scene: PlanScene) -> Bool {
            scene.elements.contains { $0.subject == id && $0.style == .featureOverhead }
        }

        private func outline(_ feature: FixedFeature) -> Path {
            Path { path in
                path.addLines(feature.footprint.corners.compactMap(mapping.viewPoint))
                path.closeSubpath()
            }
        }
    }

    /// "ignored" over each selected item an ignored finding is about (decision 1414): the studio's chrome, drawn over the
    /// plan and never by the renderer, so no plan a model reads or a golden holds it.
    struct IgnoredTags: View {
        let itemIDs: [String]
        let layout: AtelierCore.Layout?
        let mapping: PlanMapping
        @Environment(\.studioColors) private var colors

        var body: some View {
            ForEach(itemIDs, id: \.self) { id in
                if let item = layout?.item(id),
                    let anchor = Self.anchor(item.footprint.corners.compactMap(mapping.viewPoint))
                {
                    CanvasPill {
                        Text(IgnoredFindingText.canvasTag)
                            .font(.caption)
                            .foregroundStyle(colors.secondaryText)
                    }
                    .fixedSize()
                    .position(anchor)
                }
            }
            .allowsHitTesting(false)
            // The Ignored group says it in words.
            .accessibilityHidden(true)
        }

        /// The pill's center: over the middle of the box's top edge, clear of it, or under its top edge when the pill
        /// would leave the canvas there.
        static func anchor(_ corners: [CGPoint]) -> CGPoint? {
            guard let left = corners.map(\.x).min(), let right = corners.map(\.x).max(),
                let top = corners.map(\.y).min()
            else { return nil }
            let above = top - 16
            return CGPoint(x: (left + right) / 2, y: above < 12 ? top + 16 : above)
        }
    }

    /// The plan's drop target for a piece dragged from the sidebar (decision 490): while the pointer moves it tells the
    /// model where, which works out what a drop would do; the drop reads the piece from the drag's data, of a private
    /// type only a piece row's drag carries (decision 498).
    struct PieceDropDelegate: DropDelegate {
        let model: StudioModel
        let mapping: PlanMapping

        func validateDrop(info: DropInfo) -> Bool {
            info.hasItemsConforming(to: [PieceDrag.type]) && model.draggedPieceID != nil && model.canPlacePiece
        }

        func dropEntered(info: DropInfo) {
            model.pieceHovered(
                at: mapping.roomPoint(info.location), standing: CanvasKeys.stands(NSEvent.modifierFlags))
        }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            model.pieceHovered(
                at: mapping.roomPoint(info.location), standing: CanvasKeys.stands(NSEvent.modifierFlags))
            return DropProposal(operation: .copy)
        }

        func dropExited(info: DropInfo) {
            model.pieceHovered(at: nil)
        }

        func performDrop(info: DropInfo) -> Bool {
            let model = model
            let standing = CanvasKeys.stands(NSEvent.modifierFlags)
            guard let point = mapping.roomPoint(info.location),
                let provider = info.itemProviders(for: [PieceDrag.type]).first
            else {
                model.endPieceDrag()
                return false
            }
            _ = provider.loadDataRepresentation(forTypeIdentifier: PieceDrag.type.identifier) { data, _ in
                Task { @MainActor in
                    guard let data, let pieceID = StudioModel.pieceID(fromDragData: data) else {
                        model.endPieceDrag()
                        return
                    }
                    await model.dropPiece(pieceID, at: point, standing: standing)
                }
            }
            return true
        }
    }

    /// What a dragged piece would do, drawn over the plan: the item of its kind it would go on, outlined in the
    /// accent; the new item's footprint at the drop, filled faintly and dashed, its front edge solid, with Option held over
    /// the piece it stands on; or why a drop there does nothing, or what Option would do, in a pill at the top.
    struct PieceDropOverlay: View {
        let hover: StudioModel.PieceDropHover
        let mapping: PlanMapping
        @Environment(\.studioColors) private var colors

        var body: some View {
            switch hover.preview {
            case .target(_, let footprint):
                outline(footprint)
                    .fill(colors.accent.opacity(0.18))
                    .overlay(outline(footprint).stroke(colors.accent, lineWidth: 3))
                    .allowsHitTesting(false)
            case .newItem(let footprint):
                outline(footprint)
                    .fill(colors.accent.opacity(0.14))
                    .overlay(outline(footprint).stroke(colors.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4])))
                    // The front edge solid and heavier, so the way the new item faces reads.
                    .overlay(front(footprint).stroke(colors.accent, lineWidth: 4))
                    .allowsHitTesting(false)
                if let hint = hover.hint { pill(hint) }
            case .standing(let supportID, let support, let footprint):
                StandingOverlay(support: support, message: "Stands on \(supportID)", mapping: mapping)
                outline(footprint)
                    .fill(colors.accent.opacity(0.14))
                    .overlay(outline(footprint).stroke(colors.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4])))
                    .overlay(front(footprint).stroke(colors.accent, lineWidth: 4))
                    .allowsHitTesting(false)
            case .refused(let message): pill(hover.hint ?? message)
            }
        }

        private func pill(_ message: String) -> some View {
            VStack {
                CanvasPill {
                    Text(message).font(.callout)
                }
                .padding(.top, 14)
                Spacer()
            }
            .allowsHitTesting(false)
        }

        /// The footprint's front edge: its first two corners (`OrientedBox.corners`).
        private func front(_ corners: [Vec2]) -> Path {
            var path = Path()
            let points = corners.prefix(2).compactMap(mapping.viewPoint)
            guard points.count == 2 else { return path }
            path.addLines(points)
            return path
        }

        private func outline(_ corners: [Vec2]) -> Path {
            var path = Path()
            let points = corners.compactMap(mapping.viewPoint)
            guard points.count >= 3 else { return path }
            path.addLines(points)
            path.closeSubpath()
            return path
        }
    }
#endif
