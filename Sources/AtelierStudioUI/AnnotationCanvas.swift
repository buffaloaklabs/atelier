#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The import mode's plan (decision 363): the room alone, with each wall and opening marked by where it came from
    /// and what is still open, the open rows numbered as in the checklist, the selected row's subject outlined, and a
    /// door's proposed or previewed swing drawn dashed. A click within 0.3 m of a wall or opening, or inside a closet,
    /// selects its row. A found room's checked closets are drawn dashed until it is added (decision 1325), and what
    /// the closet sheet describes while it is open (decision 1440). The plan's fixed objects are drawn dashed there too,
    /// with a line on how to bring them in (decision 1841).
    struct AnnotationCanvas: View {
        @Bindable var model: StudioModel
        /// The fixed objects of the found room shown, and which room they are of.
        @State private var foundFeatures: (subject: FoundSubject, boxes: [OrientedBox])?

        private struct FoundSubject: Equatable {
            var importID: String
            var index: Int
        }

        var body: some View {
            if let state = model.annotation {
                let sheet = model.closetSheet.flatMap { $0.slug == state.slug ? $0 : nil }
                plan(
                    scene: state.scene, room: state.room, marks: state.marks,
                    checklist: state.checklist, selected: state.selectedRow, proposals: state.proposals,
                    preview: state.preview, title: state.room.name, caption: "Filling in",
                    proposedClosets: sheet?.preview.map { [$0] } ?? [], newDoor: sheet?.previewDoor)
            } else if let update = model.roomUpdate, let review = update.review, let scene = update.scene {
                UpdatedRoomPlan(plan: review.plan, scene: scene)
            } else if let review = model.importReview {
                let subject = FoundSubject(importID: review.record.id, index: review.selectedRoom)
                plan(
                    scene: review.scene, room: review.found.room, marks: review.marks, checklist: review.checklist,
                    selected: nil, proposals: review.found.proposals, preview: nil, title: review.found.name,
                    caption: review.found.floor.map { "Found on \($0)" } ?? "Found",
                    proposedClosets: review.closets,
                    proposedFeatures: foundFeatures?.subject == subject ? foundFeatures?.boxes ?? [] : []
                )
                .task(id: subject) {
                    let reading = await model.foundFeatures(
                        subject.index, ceilingHeight: review.found.room.ceilingHeight
                    ).room
                    guard !Task.isCancelled else { return }
                    let placed = reading.proposals.filter { $0.placement == .placed }
                    foundFeatures = (subject, placed.map(\.feature.footprint))
                }
            } else {
                ContentUnavailableView("Nothing Imported", systemImage: "square.and.arrow.down")
            }
        }

        private func plan(
            scene: PlanScene, room: Room, marks: AnnotationMarks, checklist: AnnotationChecklist, selected: String?,
            proposals: MagicPlanProposals, preview: Room?, title: String, caption: String,
            proposedClosets: [Closet] = [], newDoor: NewClosetDoor? = nil, proposedFeatures: [OrientedBox] = []
        ) -> some View {
            VStack(spacing: 0) {
                GeometryReader { geometry in
                    ZStack(alignment: .topLeading) {
                        PlanCanvas(scene: scene)
                        MarksLayer(
                            scene: scene, room: room, marks: marks, checklist: checklist,
                            selectedSubject: selected.flatMap { checklist.row($0)?.subject }, proposals: proposals,
                            preview: preview, selectedRow: selected, proposedClosets: proposedClosets,
                            proposedFeatures: proposedFeatures)
                        // The closet sheet's new door; its closet is drawn with the marks.
                        ClosetPreview(
                            closet: nil, door: newDoor, room: room,
                            mapping: PlanMapping(scene: scene, size: geometry.size))
                        VStack(alignment: .leading, spacing: 8) {
                            PaneTitle(title: title, caption: caption)
                            MarksLegend(marks: marks)
                            if let line = RoomUpdateText.foundFeatures(proposedFeatures.count) {
                                CanvasPill { Text(line).font(.caption) }
                            }
                        }
                        .padding(14)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        guard model.annotation != nil else { return }
                        let subject = MarksLayer.subject(
                            at: location, size: geometry.size, scene: scene, room: room)
                        guard let subject else { return }
                        let rows = checklist.open + checklist.answered
                        if let row = rows.first(where: { $0.subject == subject }) { model.selectRow(row.id) }
                    }
                }
            }
        }
    }

    /// The marks over the plan, in the plan's own scene units through its frame.
    struct MarksLayer: View {
        @Environment(\.studioColors) private var colors
        let scene: PlanScene
        let room: Room
        let marks: AnnotationMarks
        let checklist: AnnotationChecklist
        let selectedSubject: String?
        let proposals: MagicPlanProposals
        let preview: Room?
        let selectedRow: String?
        /// The closets a found room would be added with, or the one the closet sheet describes.
        var proposedClosets: [Closet] = []
        /// The fixed objects of a found room's plan, not in the room yet.
        var proposedFeatures: [OrientedBox] = []

        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            Canvas { context, size in
                guard let map = MarksLayer.mapping(size: size, scene: scene, colorScheme: colorScheme) else { return }
                let numbers = MarksLayer.numbers(checklist)
                let wall = colors.plan.style(.closetWall).stroke.map(StudioColors.color) ?? colors.secondaryText
                for closet in proposedClosets {
                    context.stroke(
                        MarksLayer.path(closet, map: map), with: .color(wall),
                        style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                }
                for box in proposedFeatures {
                    var path = Path()
                    path.addLines(box.corners.map(map))
                    path.closeSubpath()
                    context.fill(path, with: .color(wall.opacity(0.12)))
                    context.stroke(path, with: .color(wall), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                }
                for closet in room.closets ?? [] { draw(closet, number: numbers[closet.id], map: map, in: &context) }
                for wall in room.walls {
                    draw(
                        segment: wall.segment, mark: marks[wall.id], id: wall.id, number: numbers[wall.id], map: map,
                        in: &context)
                }
                for opening in room.openings {
                    guard let span = opening.segment(in: room) else { continue }
                    let mark = marks[opening.id]
                    draw(segment: span, mark: mark, id: opening.id, number: numbers[opening.id], map: map, in: &context)
                    if mark == .proposed, let swing = proposals.swings[opening.id] {
                        drawSwing(opening, swing: swing, map: map, in: &context)
                    }
                    if mark == .unconfirmed {
                        let point = map(
                            span.midpoint + (room.wall(opening.wallID)?.inwardNormal ?? Vec2(x: 0, z: 0)) * 0.25)
                        context.draw(
                            Text(Image(systemName: "ruler")).font(.system(size: 11)).foregroundColor(colors.soft),
                            at: point)
                    }
                    if mark == .annotated {
                        let point = map(
                            span.midpoint + (room.wall(opening.wallID)?.inwardNormal ?? Vec2(x: 0, z: 0)) * 0.25)
                        context.draw(
                            Text(Image(systemName: "checkmark")).font(.system(size: 10, weight: .bold))
                                .foregroundColor(colors.done), at: point)
                    }
                }
                // A swing being edited, drawn on its door before it is saved.
                if let preview, let id = selectedSubject, let opening = preview.opening(id), let swing = opening.swing {
                    drawSwing(opening, swing: swing, map: map, in: &context, room: preview)
                }
                if marks["ceiling"] == .unconfirmed {
                    let center =
                        room.outlinePolygon.vertices.reduce(Vec2(x: 0, z: 0), +)
                        * (1 / Double(max(room.outline.count, 1)))
                    // On the floor's color, so what the plan draws there does not run through the words (decision 2123).
                    let words = context.resolve(
                        Text("\(Image(systemName: "ruler")) Ceiling \(Length.feetAndInches(room.ceilingHeight))")
                            .font(.system(size: 11)).foregroundColor(colors.soft))
                    let point = map(center)
                    let measured = words.measure(in: size)
                    let back = CGRect(
                        x: point.x - measured.width / 2, y: point.y - measured.height / 2, width: measured.width,
                        height: measured.height
                    ).insetBy(dx: -4, dy: -2)
                    let floor = colors.plan.style(.floor).fill.map(StudioColors.color) ?? .clear
                    context.fill(Path(roundedRect: back, cornerRadius: 4), with: .color(floor))
                    context.draw(words, at: point)
                }
            }
            .allowsHitTesting(false)
        }

        private func color(_ mark: AnnotationMarks.Mark) -> Color? {
            MarksLayer.color(mark, colors: colors)
        }

        /// A mark's color in the palette's import mapping (decision 415): open and proposed in the accent, a problem
        /// in the problem color, unconfirmed in the soft color, answered in the done color.
        static func color(_ mark: AnnotationMarks.Mark, colors: StudioColors) -> Color? {
            token(mark, palette: colors.palette).map(StudioColors.color)
        }

        static func token(_ mark: AnnotationMarks.Mark, palette: StudioPalette) -> PlanTheme.Color? {
            switch mark {
            case .open, .proposed: palette.accent
            case .problem: palette.problem
            case .unconfirmed: palette.soft
            case .annotated: palette.done
            case .detected, .inferred, .unknown: nil
            }
        }

        private func draw(
            segment: Segment, mark: AnnotationMarks.Mark, id: String, number: Int?, map: (Vec2) -> CGPoint,
            in context: inout GraphicsContext
        ) {
            let selected = id == selectedSubject
            if selected {
                var path = Path()
                path.move(to: map(segment.a))
                path.addLine(to: map(segment.b))
                context.stroke(
                    path, with: .color(.primary.opacity(0.35)), style: StrokeStyle(lineWidth: 10, lineCap: .round))
            }
            guard let color = color(mark) else { return }
            var path = Path()
            path.move(to: map(segment.a))
            path.addLine(to: map(segment.b))
            context.stroke(
                path, with: .color(color), style: StrokeStyle(lineWidth: mark == .annotated ? 3 : 5, lineCap: .round))
            if let number {
                let point = map(segment.midpoint)
                let badge = Path(ellipseIn: CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18))
                context.fill(badge, with: .color(color))
                context.draw(
                    Text("\(number)").font(.system(size: 10, weight: .bold)).foregroundColor(.white), at: point)
            }
        }

        /// A closet's outline when its row is selected, and the number of its ceiling's row while that is to measure.
        private func draw(
            _ closet: Closet, number: Int?, map: (Vec2) -> CGPoint, in context: inout GraphicsContext
        ) {
            if closet.id == selectedSubject {
                context.stroke(
                    MarksLayer.path(closet, map: map), with: .color(.primary.opacity(0.35)),
                    style: StrokeStyle(lineWidth: 10, lineJoin: .round))
            }
            guard let number, let corner = closet.outline.first else { return }
            let point = map(corner)
            context.fill(
                Path(ellipseIn: CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18)),
                with: .color(colors.soft))
            context.draw(Text("\(number)").font(.system(size: 10, weight: .bold)).foregroundColor(.white), at: point)
        }

        static func path(_ closet: Closet, map: (Vec2) -> CGPoint) -> Path {
            var path = Path()
            path.addLines(closet.outline.map(map))
            path.closeSubpath()
            return path
        }

        private func drawSwing(
            _ opening: Opening, swing: DoorSwing, map: (Vec2) -> CGPoint, in context: inout GraphicsContext,
            room: Room? = nil
        ) {
            let room = room ?? self.room
            guard let span = opening.segment(in: room), let inward = opening.inwardNormal(in: room) else { return }
            var swung = opening
            swung.swing = swing
            // One leaf at its hinge, or a pair's two half-width leaves, one at each end (decision 860); a swing that
            // does not yet say its direction (a pair MagicPlan proposed) draws nothing.
            let leaves = swing.style == .hinged && swing.isComplete ? swung.hingedLeaves : []
            let normal = swing.direction == .outward ? inward * -1 : inward
            for (hinge, radius) in leaves {
                let hingePoint = hinge == .nearStart ? span.a : span.b
                let closed = hinge == .nearStart ? span.direction : span.direction * -1
                let sweep = closed.rotated(byDegrees: 90).dot(normal) > 0 ? 90.0 : -90.0
                var arc = Path()
                arc.move(to: map(hingePoint + closed * radius))
                for step in 1...24 {
                    let direction = closed.rotated(byDegrees: sweep * Double(step) / 24)
                    arc.addLine(to: map(hingePoint + direction * radius))
                }
                arc.addLine(to: map(hingePoint))
                context.stroke(
                    arc, with: .color(colors.accent), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
            }
        }

        /// The number each open row's subject carries: its place among the open rows.
        static func numbers(_ checklist: AnnotationChecklist) -> [String: Int] {
            var numbers: [String: Int] = [:]
            for (index, row) in checklist.open.enumerated() {
                if let subject = row.subject, numbers[subject] == nil { numbers[subject] = index + 1 }
            }
            return numbers
        }

        /// Room meters to view points, as `PlanCanvas` draws the scene in a view of `size`.
        static func mapping(size: CGSize, scene: PlanScene, colorScheme: ColorScheme) -> ((Vec2) -> CGPoint)? {
            guard let frame = scene.frame else { return nil }
            let painter = PlanPainter(
                scene: scene, detail: .full, theme: colorScheme == .dark ? .dark : .light, drag: nil)
            let viewport = painter.viewport(size: size, zoom: 1, pan: .zero)
            let region = painter.region
            return { point in
                let scenePoint = frame.scenePoint(point)
                let view = viewport.viewPoint(
                    PlanScene.Point(x: scenePoint.x - region.minX, y: scenePoint.y - region.minY))
                return CGPoint(x: view.x, y: view.y)
            }
        }

        /// The wall or opening within 0.3 m of a click, an opening before its wall; else the closet clicked in.
        static func subject(at location: CGPoint, size: CGSize, scene: PlanScene, room: Room) -> String? {
            guard let frame = scene.frame else { return nil }
            let painter = PlanPainter(scene: scene, detail: .full, theme: .light, drag: nil)
            let scenePoint = painter.scenePoint(
                viewX: location.x, viewY: location.y, size: size, zoom: 1, pan: .zero)
            let point = frame.roomPoint(scenePoint)
            let openings = room.openings.compactMap { opening in
                opening.segment(in: room).map { (opening.id, $0.distance(to: point)) }
            }
            if let nearest = openings.min(by: { $0.1 < $1.1 }), nearest.1 <= 0.3 { return nearest.0 }
            let walls = room.walls.map { ($0.id, $0.segment.distance(to: point)) }
            if let nearest = walls.min(by: { $0.1 < $1.1 }), nearest.1 <= 0.3 { return nearest.0 }
            return room.closets?.first { $0.polygon.contains(point) }?.id
        }
    }

    /// The marks shown, named.
    struct MarksLegend: View {
        let marks: AnnotationMarks
        @Environment(\.studioColors) private var colors

        /// Each mark shown with its words. An open answer and MagicPlan's proposal are drawn in one color (decision
        /// 415), so together they share one entry (decision 1556).
        static func names(_ shown: Set<AnnotationMarks.Mark>) -> [(AnnotationMarks.Mark, String)] {
            let both = shown.isSuperset(of: [.open, .proposed])
            let names: [(AnnotationMarks.Mark, String)] = [
                (.open, both ? "To answer, or proposed by MagicPlan" : "To answer"),
                (.proposed, "Proposed by MagicPlan"), (.unconfirmed, "To measure"), (.problem, "Problem"),
                (.annotated, "Answered"),
            ]
            return names.filter { shown.contains($0.0) && !(both && $0.0 == .proposed) }
        }

        var body: some View {
            let shown = Set(marks.marks.values)
            let visible: [(AnnotationMarks.Mark, String, Color)] = Self.names(shown).map { entry in
                (entry.0, entry.1, MarksLayer.color(entry.0, colors: colors) ?? colors.secondaryText)
            }
            if !visible.isEmpty {
                HStack(spacing: 10) {
                    ForEach(visible, id: \.1) { entry in
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 1.5).fill(entry.2).frame(width: 14, height: 4)
                            Text(entry.1).font(.caption)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }
#endif
