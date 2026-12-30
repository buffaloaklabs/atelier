import AtelierCore
import AtelierVisionKit
import Foundation
import SwiftUI
import simd

/// Lining the room up (decisions 520, 521 and 528): the fit's words, Accept, Turn, Use Two Corners, the nudge pad and
/// Adjust, with a small plan naming the two corners. The words are `AlignmentText`'s; the steps are `AlignmentSession`'s.
struct AlignmentPanel: View {
    let model: HeadsetModel
    let tracking: RoomTracking
    @State private var failure: String?
    /// Whether the room has waited long for its anchor, so Align Again is offered.
    @State private var waitedLong = false

    /// How long a room waits for its remembered anchor before Align Again is offered (decision 533).
    static let anchorPatience: Duration = .seconds(10)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let name = model.scene?.message.layoutName { Text(name).font(.title2) }
            ForEach(lines, id: \.self) { line in Text(line) }
            steps
            if model.hasProposals { finishes }
            if let failure { Text(failure).foregroundStyle(.red) }
        }
        .padding(24)
        .frame(width: 460)
        .glassBackgroundEffect()
        .task(id: isWaitingForAnchor) {
            waitedLong = false
            guard isWaitingForAnchor else { return }
            try? await Task.sleep(for: Self.anchorPatience)
            if !Task.isCancelled { waitedLong = true }
        }
    }

    private var isWaitingForAnchor: Bool {
        model.alignment.phase == .waitingForAnchor
    }

    private var alignAgain: some View {
        Button("Align Again") { model.realign() }
    }

    private var lines: [String] {
        [tracking.problem, model.invalidLine, model.anotherRoomLine].compactMap(\.self)
    }

    private var lengths: [String: Double] {
        Dictionary(uniqueKeysWithValues: (model.alignment.room?.walls ?? []).map { ($0.id, $0.length) })
    }

    @ViewBuilder private var steps: some View {
        switch model.alignment.phase {
        case .noRoom:
            Text("Send a room from Drawing Room on your Mac.")
        case .waitingForAnchor:
            Text("Looking for where you placed this room. Look around it.")
            if waitedLong { alignAgain }
        case .fitting(let fit):
            Text(AlignmentText.fitWords(fit))
            HStack {
                Button("Accept") { model.alignment.accept() }
                    .disabled(!model.alignment.showsPieces)
                twoCorners
            }
        case .choosingTurn(let alternatives, let index):
            Text(AlignmentText.chooseTurn)
            Text("Turn \(index + 1) of \(alternatives.count).")
            HStack {
                Button("Turn") { model.alignment.chooseNextTurn() }
                Button("Accept") { model.alignment.accept() }
                twoCorners
            }
        case .corners(let pinched, let pair):
            if pinched.count < pair.count {
                Text(AlignmentText.cornerPrompt(pair[pinched.count], number: pinched.count + 1, lengths: lengths))
            }
            if let error = model.alignment.cornerError { Text(AlignmentText.cornerError(error)) }
            if let room = model.alignment.room { CornerPlan(room: room, pair: pair) }
            alignAgain
        case .confirming(_, let check):
            if let check, let words = AlignmentText.cornerCheck(check) { Text(words) }
            Text("Nudge the room until it lines up, then Accept.")
            NudgePad { step in
                model.alignment.nudge(step, facing: tracking.facing() ?? Vec2(x: 0, z: -1))
            }
            HStack {
                Button("Accept") { Task { await anchor() } }
                twoCorners
                alignAgain
            }
        case .anchored:
            HStack {
                Button("Place Pieces") { model.startPlacing() }.disabled(!model.canPlacePieces)
                // Only a Mac that makes changes brings it.
                if model.canChangePieces { Button(PieceChangingText.title) { model.startChanging() } }
            }
            HStack {
                Button("Adjust") { tracking.adjustAlignment(of: model) }
                alignAgain
            }
            // The mode's last save may have failed as it ended.
            if let problem = model.placementProblem { Text(problem) }
        case .trackingLost:
            Text(AlignmentText.trackingLost)
            alignAgain
        }
    }

    /// The Finishes switch, the paint depth and the paint's words (decision 847).
    @ViewBuilder private var finishes: some View {
        Divider()
        Toggle("Finishes", isOn: Binding(get: { model.showsFinishes }, set: { model.setShowsFinishes($0) }))
        if model.showsFinishes {
            HStack {
                Text("Paint depth")
                Spacer()
                Button {
                    model.stepPaintDepth(by: -1)
                } label: {
                    Label("Less", systemImage: "minus").labelStyle(.iconOnly)
                }
                .accessibilityLabel("Paint depth less")
                .disabled(model.paintDepth <= ScenePaint.paintDepthRange.lowerBound)
                Text("\(Int((model.paintDepth * 100).rounded())) cm").monospacedDigit()
                Button {
                    model.stepPaintDepth(by: 1)
                } label: {
                    Label("More", systemImage: "plus").labelStyle(.iconOnly)
                }
                .accessibilityLabel("Paint depth more")
                .disabled(model.paintDepth >= ScenePaint.paintDepthRange.upperBound)
            }
        }
        ForEach(model.paintLines, id: \.self) { line in
            Text(line).font(.callout).foregroundStyle(.secondary)
        }
    }

    private var twoCorners: some View {
        Button("Use Two Corners") { model.alignment.useTwoCorners() }
    }

    /// Accept while confirming: a world anchor at the room's place, remembered for the room. The new anchor is added
    /// before the old one is removed, and kept only if the same room is still confirming the same place once it is
    /// added; else it is removed and nothing changes (decision 533).
    private func anchor() async {
        guard case .confirming(let transform, _) = model.alignment.phase,
            let roomID = model.alignment.roomID
        else { return }
        let old = model.rememberedAnchorID
        let id: UUID
        do {
            id = try await tracking.addAnchor(at: AnchorPose.matrix(transform, floorHeight: tracking.floorHeight))
        } catch {
            failure = "The room could not be anchored (\(error.localizedDescription)). Try Accept again."
            return
        }
        guard model.alignment.roomID == roomID, case .confirming(let now, _) = model.alignment.phase, now == transform
        else {
            await tracking.removeAnchor(id)
            return
        }
        do {
            try model.anchorAccepted(id)
        } catch {
            await tracking.removeAnchor(id)
            failure = "The room could not be remembered (\(error.localizedDescription)). Try Accept again."
            return
        }
        failure = nil
        model.alignment.accept()
        if let old, old != id { await tracking.removeAnchor(old) }
    }
}

/// The nudge pad: half a degree of turn either way, and a centimeter forward, back, left or right of where the owner
/// faces.
private struct NudgePad: View {
    let nudge: (NudgeStep) -> Void

    var body: some View {
        Grid(horizontalSpacing: 8, verticalSpacing: 8) {
            GridRow {
                button("Turn Left", "arrow.counterclockwise", .turnLeft)
                button("Forward", "arrow.up", .forward)
                button("Turn Right", "arrow.clockwise", .turnRight)
            }
            GridRow {
                button("Left", "arrow.left", .left)
                button("Back", "arrow.down", .back)
                button("Right", "arrow.right", .right)
            }
        }
    }

    private func button(_ title: String, _ symbol: String, _ step: NudgeStep) -> some View {
        Button {
            nudge(step)
        } label: {
            Label(title, systemImage: symbol).labelStyle(.iconOnly)
        }
        .accessibilityLabel(title)
    }
}

/// The room's plan from above, +z down the page as every plan is, with the two corners to pinch numbered.
private struct CornerPlan: View {
    let room: Room
    let pair: [PlanCorner]

    var body: some View {
        Canvas { context, size in
            let points = room.outline
            guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
                let minZ = points.map(\.z).min(), let maxZ = points.map(\.z).max()
            else { return }
            let margin = 18.0
            let scale = min(
                (size.width - 2 * margin) / max(maxX - minX, 0.01), (size.height - 2 * margin) / max(maxZ - minZ, 0.01))
            func place(_ point: Vec2) -> CGPoint {
                CGPoint(x: margin + (point.x - minX) * scale, y: margin + (point.z - minZ) * scale)
            }
            var path = Path()
            path.addLines(points.map(place))
            path.closeSubpath()
            context.stroke(path, with: .color(.primary), lineWidth: 2)
            for (index, corner) in pair.enumerated() {
                let center = place(corner.vertex)
                let circle = Path(ellipseIn: CGRect(x: center.x - 10, y: center.y - 10, width: 20, height: 20))
                context.fill(circle, with: .color(.blue))
                context.draw(Text("\(index + 1)").bold().foregroundStyle(.white), at: center)
            }
        }
        .frame(width: 220, height: 160)
        .accessibilityLabel("The room's plan, with corners 1 and 2 marked")
    }
}
