#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import SwiftUI

    /// The capture sheet (decision 427): the progress of building the models, with Cancel and the photos skipped, and
    /// that it works the Mac hard; a failure, with the iPhone's own model offered when the capture holds one; then the
    /// working model on a floor with its front marked, the turns, and its size after the turn.
    struct CaptureSheet: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let state: StudioModel.CaptureSheetState

        var body: some View {
            if let retexture = model.retexture, retexture.target == .placing {
                RetextureView(model: model, state: retexture)
                    .padding(20)
                    .frame(width: 520, alignment: .leading)
            } else {
                content
            }
        }

        private var content: some View {
            FittedSheet {
                VStack(alignment: .leading, spacing: 14) {
                    Text(state.listing == nil ? "Import Capture" : "Turn the model to face front")
                        .font(.title2.weight(.semibold))
                    if state.listing == nil {
                        Text(CaptureSheetText.sourceLine(state.source)).foregroundStyle(.secondary)
                    } else {
                        Text("Add from Product Page").foregroundStyle(.secondary)
                    }
                    switch state.phase {
                    case .processing(let progress): processing(progress)
                    case .failed(let reason, let fallback): failed(reason, fallback: fallback)
                    case .placing(let placing): placingView(placing)
                    case .finishing: finishing
                    }
                    if let problem = state.problem {
                        Text(problem).font(.callout).foregroundStyle(colors.hard)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } buttons: {
                buttons
            }
            .frame(width: 520, alignment: .leading)
        }

        private func processing(_ progress: CaptureProgress) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: progress.fraction) {
                    Text(progress.stage ?? "Starting")
                } currentValueLabel: {
                    Text(CaptureSheetText.progressLine(progress))
                }
                Text(CaptureSheetText.heavyWork)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        private func failed(_ reason: String, fallback: URL?) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                Label(reason, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(colors.hard)
                    .fixedSize(horizontal: false, vertical: true)
                if fallback != nil {
                    Text(CaptureSheetText.fallbackOffer)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        private func placingView(_ placing: StudioModel.CaptureSheetState.Placing) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(PieceSheet.modelBackdrop(isDrawn: placing.preview != nil, colors))
                    if let preview = placing.preview {
                        Image(decorative: preview, scale: 2).resizable().scaledToFit()
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    if let before = placing.before {
                        VStack(spacing: 2) {
                            Image(decorative: before, scale: 2).resizable().scaledToFit()
                            Text("Before").font(.caption2).foregroundStyle(Color(white: 0.35))
                        }
                        .padding(6)
                        .frame(width: 150, height: 120)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.97)))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(white: 0.8)))
                        .padding(8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("The model before its finishes")
                    }
                }
                .frame(width: 480, height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                Text(CaptureSheetText.frontHint)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("90° Left", systemImage: "rotate.left") { model.turnCapture(by: 90) }
                    Button("90° Right", systemImage: "rotate.right") { model.turnCapture(by: -90) }
                    Button("1° Left") { model.turnCapture(by: 1) }
                        .help("Turn left by one degree")
                    Button("1° Right") { model.turnCapture(by: -1) }
                        .help("Turn right by one degree")
                    Button("No Turn") { model.resetCaptureTurn() }
                        .help("Turn the model back to how it was captured")
                    Button("Square Up") { model.squareUpCapture() }
                        .help("Turn to the nearest angle at which the model fits its box most tightly")
                }
                .controlSize(.small)
                let size = CaptureSheetText.sizeLines(state, placing)
                Text(size.line).font(.callout.monospacedDigit())
                if let note = size.note {
                    Text(note)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if placing.isPhoneModel {
                    Text(CaptureSheetText.phoneModelNote).font(.caption).foregroundStyle(.secondary)
                } else if placing.skippedPhotos > 0 {
                    Text(CaptureSheetText.skippedLine(placing.skippedPhotos)).font(.caption).foregroundStyle(.secondary)
                }
                if let note = LevelsOfDetail.heavyNote(triangles: placing.triangles) {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let listing = state.listing {
                    HStack(spacing: 8) {
                        if let line = SelectionText.handLine(
                            selection: listing.selection, modelHand: listing.modelHand, mirrored: listing.mirrored,
                            kind: listing.kind)
                        {
                            Text(line).font(.callout)
                        }
                        Spacer()
                        if model.listingServices?.finisher != nil, listing.retexture == nil {
                            Button(
                                listing.mirrored ? "Undo Mirror" : "Mirror",
                                systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right"
                            ) { model.mirrorPlacingModel() }
                            .controlSize(.small)
                            .help("Mirror the model across its own left and right, for the other hand")
                        }
                    }
                    ForEach(AppliedFinish.Part.allCases, id: \.self) { part in
                        if listing.available.contains(part), let line = FinishPlan.line(part, choice: listing.choice) {
                            Toggle(
                                isOn: Binding(
                                    get: { listing.parts.contains(part) }, set: { _ in model.toggleFinish(part) })
                            ) {
                                Text(line).font(.callout).fixedSize(horizontal: false, vertical: true)
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                    ForEach(Array(state.notes.enumerated()), id: \.offset) { _, note in
                        Text(note).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if model.canRetexturePlacing {
                        Button("Retexture with Tripo…") { model.retexturePlacingModel() }
                            .controlSize(.small)
                            .help("Not right? Have Tripo paint the textures instead, paid, and compare the two")
                    }
                }
            }
        }

        private var finishing: some View {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Preparing the model…").foregroundStyle(.secondary)
            }
        }

        @ViewBuilder private var buttons: some View {
            Group {
                Button("Cancel", role: .cancel) { model.cancelCapture() }
                    .keyboardShortcut(.cancelAction)
                switch state.phase {
                case .failed(_, let fallback?):
                    Button("Use the iPhone's Model") {
                        _ = fallback
                        model.useFallbackModel()
                    }
                    .keyboardShortcut(.defaultAction)
                case .placing:
                    Button(state.returnTo?.pieceID == nil ? "Continue" : "Use Model") {
                        Task { await model.finishCapture() }
                    }
                    .keyboardShortcut(.defaultAction)
                default:
                    EmptyView()
                }
            }
        }
    }

    /// The capture sheet's words.
    enum CaptureSheetText {
        static let heavyWork =
            "Drawing Room is building a medium-detail model to work with and a full-detail one to keep. This works the "
            + "Mac's processor and graphics hard and takes a few minutes; one capture is processed at a time."

        static let fallbackOffer =
            "The capture also holds the model the iPhone made. It has less detail than the Mac's would, but it can be "
            + "used now."

        static let phoneModelNote = "This is the iPhone's own lower-detail model; no full-detail model is kept."

        static let frontHint =
            "Turn the model until its front faces the orange arrow: the arrow marks the piece's front, the side a "
            + "person faces when using it."

        static func sourceLine(_ source: PieceCapture) -> String {
            switch source {
            case .objectCapture(_, _, let count, _): "\(source.displayName) · object capture, \(count) photos"
            case .photos(_, let count): "\(source.displayName) · \(count) photos"
            case .model: "\(source.displayName) · a 3D model, used as it is"
            }
        }

        static func progressLine(_ progress: CaptureProgress) -> String {
            var parts = ["\(Int((progress.fraction * 100).rounded()))%"]
            if let seconds = progress.secondsRemaining, seconds.isFinite, seconds > 0 {
                let minutes = Int((seconds / 60).rounded(.up))
                parts.append("about \(minutes) minute\(minutes == 1 ? "" : "s") left")
            }
            if progress.skippedPhotos > 0 { parts.append(skippedLine(progress.skippedPhotos)) }
            return parts.joined(separator: " · ")
        }

        static func skippedLine(_ count: Int) -> String {
            "\(count) photo\(count == 1 ? "" : "s") skipped"
        }

        /// The placing step's size line, and under it, for a listing, the model's own size (decision 681): a listing's
        /// models are scaled to the piece's size when it is saved, so the line gives that size, not the model's, which
        /// for a generated model is not to scale.
        static func sizeLines(_ state: StudioModel.CaptureSheetState, _ placing: StudioModel.CaptureSheetState.Placing)
            -> (line: String, note: String?)
        {
            // With none of the piece's sizes given, the piece takes the model's, and the line is the model's.
            guard let pieceSize = state.pieceSize(for: placing), pieceSize != placing.size else {
                return (sizeLine(placing.size, yawDegrees: placing.yawDegrees), nil)
            }
            return (
                sizeLine(pieceSize, yawDegrees: placing.yawDegrees, scaled: true),
                modelSizeNote(placing.size, pieceSize: pieceSize)
            )
        }

        /// The size and the turn; `scaled`, a listing's piece size, which its models are scaled to (decision 681).
        static func sizeLine(_ size: ItemSize, yawDegrees: Double, scaled: Bool = false) -> String {
            let turn = (yawDegrees * 10).rounded() / 10
            let degrees = turn == turn.rounded() ? String(Int(turn)) : String(format: "%.1f", turn)
            let piece = scaled ? "The piece: " : ""
            return "\(piece)\(PieceText.size(size)) wide, deep and high · turned \(degrees)°"
        }

        /// A listing's model as made, which a generated model's is not to scale, and a warning when fitting it to the
        /// piece's size at this turn would stretch it past what saving allows (decision 454), as a wrong front does.
        static func modelSizeNote(_ modelSize: ItemSize, pieceSize: ItemSize) -> String {
            var note =
                "The model as made measures \(PieceText.size(modelSize)); it is scaled to the piece's size when the "
                + "piece is saved."
            let scales = [
                pieceSize.width / modelSize.width, pieceSize.depth / modelSize.depth,
                pieceSize.height / modelSize.height,
            ].filter { $0.isFinite && $0 > 0 }
            if let most = scales.max(), let least = scales.min(), most / least > PieceModelNormalizer.maximumStretch {
                note += " At this turn its proportions are far from the piece's: check that its front faces the arrow."
            }
            return note
        }
    }
#endif
