#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The repeat marked by hand (decision 1190; the tiled-surfaces spec's "Finding the tiling", step 5), a sheet over
    /// the finish sheet: the stored original with the repeat's box, or a plank floor's seams, and a handle at each of
    /// the box's corners to drag (`CropBox`); the repeat's width and height typed in feet and inches; the
    /// match; Accept for a size counted from the swatch; Cancel and Done. Done hands the corrected form back, and the
    /// tile area stores its new unit through `storeTiledImage`. A plank floor's box snaps to its seams and stays planks
    /// (`TileForm.recrop(to:)`), its match straight and the picker off; Not Planks tiles the box as cut instead.
    struct TileCorrectionView: View {
        @State private var form: TileForm
        /// The original drawn, perhaps reduced; the box is placed by `pixelSize`, the original's own size.
        let original: CGImage?
        let pixelSize: (width: Int, height: Int)
        let onDone: (TileForm) -> Void
        let onCancel: () -> Void
        @Environment(\.studioColors) private var colors

        init(
            form: TileForm, original: CGImage?, pixelSize: (width: Int, height: Int),
            onDone: @escaping (TileForm) -> Void, onCancel: @escaping () -> Void
        ) {
            _form = State(initialValue: form)
            self.original = original
            self.pixelSize = pixelSize
            self.onDone = onDone
            self.onCancel = onCancel
        }

        /// The swatch's area in the sheet, in points.
        static let swatchSize = CGSize(width: 520, height: 340)

        /// The matches the picker offers, in its order, with their names.
        static let matches: [(match: SurfaceTile.Match, title: String)] = [
            (.straight, "Straight"), (.halfDrop, "Half drop"), (.offset(denominator: 2), "Offset ½"),
            (.offset(denominator: 3), "Offset ⅓"), (.offset(denominator: 4), "Offset ¼"),
        ]

        private var isUnconfirmed: Bool { form.widthSource == .counted || form.heightSource == .counted }

        var body: some View {
            FittedSheet {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Mark the Repeat").font(.headline).foregroundStyle(colors.text)
                    Text(instruction)
                        .font(.callout)
                        .foregroundStyle(colors.secondaryText)
                    swatch
                        .frame(width: Self.swatchSize.width, height: Self.swatchSize.height)
                    Form {
                        LabeledContent("Repeat") {
                            HStack(spacing: 6) {
                                TextField("Width", text: side(\.repeatWidth, width: true), prompt: Text("1′ 9″"))
                                    .frame(width: 120)
                                    .accessibilityLabel("Repeat width")
                                Text(verbatim: "×").foregroundStyle(colors.secondaryText)
                                TextField("Height", text: side(\.repeatHeight, width: false), prompt: Text("2′ 3″"))
                                    .frame(width: 120)
                                    .accessibilityLabel("Repeat height")
                            }
                        }
                        Picker("Match", selection: matchSelection) {
                            ForEach(Self.matches, id: \.title) { entry in
                                Text(entry.title).tag(entry.match)
                            }
                        }
                        .disabled(form.plank != nil)
                        if let plank = form.plank {
                            LabeledContent("Planks") {
                                HStack(spacing: 8) {
                                    Text(TileText.planks(count: plank.count, faceWidth: plank.faceWidth))
                                        .foregroundStyle(colors.secondaryText)
                                    Button("Not Planks") { form.notPlanks() }
                                        .controlSize(.small)
                                }
                            }
                        }
                    }
                    .formStyle(.columns)
                    switch form.tile() {
                    case .success(let tile):
                        Text(TileText.summary(tile)).font(.callout).foregroundStyle(colors.text)
                    case .failure(let error):
                        Text(error.description).font(.callout).foregroundStyle(colors.hard)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if isUnconfirmed {
                        HStack(spacing: 8) {
                            Text(TileText.unconfirmed).font(.caption).foregroundStyle(colors.soft)
                            Button("Accept") { form.accept() }
                                .controlSize(.small)
                        }
                    }
                }
            } buttons: {
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Done") { onDone(form) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canFinish)
            }
            .frame(width: Self.swatchSize.width + 40)
        }

        private var instruction: String {
            form.plank == nil
                ? "Drag the box's corners to one repeat of the pattern."
                : "Drag the box's corners: its edges across the planks snap to the seams."
        }

        private var canFinish: Bool {
            if case .success = form.tile() { return true }
            return false
        }

        /// A side's text; typing makes the side the owner's.
        private func side(_ path: KeyPath<TileForm, LengthEntry?>, width: Bool) -> Binding<String> {
            Binding(
                get: { form[keyPath: path]?.text ?? "" },
                set: { text in
                    if width { form.typed(width: text, height: nil) } else { form.typed(width: nil, height: text) }
                })
        }

        private var matchSelection: Binding<SurfaceTile.Match> {
            Binding(get: { form.match }, set: { form.choose($0) })
        }

        private var swatch: some View {
            GeometryReader { proxy in
                let geometry = TileCropGeometry(
                    imageSize: pixelSize, viewSize: (Double(proxy.size.width), Double(proxy.size.height)))
                ZStack(alignment: .topLeading) {
                    if let original {
                        Image(decorative: original, scale: 1)
                            .resizable()
                            .interpolation(.medium)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                    TileMarks(form: form, geometry: geometry, pixelSize: pixelSize)
                    CropBox(
                        crop: form.crop, geometry: geometry, space: Self.space, onDrag: { form.recrop(to: $0) },
                        onNudge: { form.nudge($0, dx: $1, dy: $2, in: geometry) })
                }
                .coordinateSpace(name: Self.space)
            }
            .background(colors.border.opacity(0.2))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }

        private static let space = "tile-swatch"
    }
#endif
