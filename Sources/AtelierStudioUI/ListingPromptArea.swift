#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The instructions for an offer's chosen photo, under the photo picker (decision 1335): the box, and once the
    /// photo is prepared, the original with its parts beside the image that will be sent.
    struct ListingPromptArea: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let row: StudioModel.ListingRow
        /// The field's text, which follows the model's: a field bound to the model alone would go on showing what is
        /// typed past the longest instruction.
        @State private var draft = ""

        private var words: String { model.listingInstruction(for: row.id) }

        private var isPhotoChosen: Bool {
            if case .offer(_, .some) = row.phase { true } else { false }
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(PhotoInstructionText.label).font(.callout)
                    TextField(
                        PhotoInstructionText.label, text: typed, prompt: Text(PhotoInstructionText.placeholder),
                        axis: .vertical
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...3)
                    .disabled(!isPhotoChosen)
                }
                if let preparation = model.currentListingPreparation { result(preparation) }
            }
            .onAppear { draft = words }
            .onChange(of: words) { if draft != words { draft = words } }
            .onChange(of: draft) { if draft != words { draft = words } }
        }

        /// The field's text, each change written straight to the model, so no suggestion can land before it.
        private var typed: Binding<String> {
            Binding {
                draft
            } set: { text in
                guard text != draft else { return }
                draft = text
                model.setListingInstruction(text)
            }
        }

        @ViewBuilder private func result(_ preparation: StudioModel.ListingPreparation) -> some View {
            if let prepared = preparation.prepared {
                HStack(alignment: .top, spacing: 12) {
                    if let subjects = prepared.subjects {
                        MarkedListingPhoto(
                            photo: prepared.source, subjects: subjects, kept: preparation.kept,
                            toggleAt: { model.toggleListingPart(atX: $0, y: $1) },
                            toggle: { model.toggleListingPart($0) })
                    }
                    PreparedListingImage(file: prepared.file) { file, isDrawn in
                        if isDrawn {
                            model.listingPreparedPhotoShown(file)
                        } else {
                            model.listingPreparedPhotoUnreadable(file)
                        }
                    }
                }
                HStack(spacing: 8) {
                    line(
                        PhotoInstructionText.keptLine(
                            kept: preparation.kept.count, of: prepared.subjects?.subjects.count ?? 0))
                    if preparation.state == .preparing { ProgressView().controlSize(.small) }
                    Spacer()
                    useOriginal
                }
                if let problem = preparation.problem { line(problem, color: colors.hard) }
                ForEach(prepared.notes, id: \.self) { line($0) }
            } else {
                switch preparation.state {
                case .preparing:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Preparing the photo…").font(.callout).foregroundStyle(.secondary)
                    }
                case .failed(let reason):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        line(reason, color: colors.hard)
                        Spacer()
                        useOriginal
                    }
                case .idle, .ready: EmptyView()
                }
            }
        }

        private var useOriginal: some View {
            Button("Use the Original") { model.useOriginalListingPhoto() }.controlSize(.small)
        }

        private func line(_ text: String, color: Color? = nil) -> some View {
            Text(text).font(.callout).foregroundStyle(color.map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The offer's last button (decision 1335): Prepare Photo while the box holds words not carried out, else Generate
    /// at its price.
    struct ListingOfferActionButton: View {
        let model: StudioModel
        let row: StudioModel.ListingRow
        let hasPhoto: Bool

        var body: some View {
            Group {
                switch model.listingOfferButton(for: row) {
                case .generate(let price):
                    let generate = Button("Generate for \(price.words)") { model.confirmGeneration() }
                        .disabled(!hasPhoto || row.addingOwnPhotos > 0)
                    // Without Return it keeps the default button's look.
                    if model.listingOfferTakesReturn(for: row) {
                        generate
                    } else {
                        generate.buttonStyle(.borderedProminent)
                    }
                case .prepare:
                    Button("Prepare Photo") { model.prepareListingPhoto() }.disabled(row.addingOwnPhotos > 0)
                case .preparing:
                    Button("Prepare Photo") {}.disabled(true)
                }
            }
            .keyboardShortcut(model.listingOfferTakesReturn(for: row) ? .defaultAction : nil)
        }
    }

    /// The tallest the original and the prepared image are drawn, in points.
    private let previewHeight: CGFloat = 220

    /// The chosen photo with its parts boxed: the kept ones ringed at full strength, the rest at 0.4 opacity. A click
    /// on a part keeps or drops it; VoiceOver reads each part as a toggle.
    private struct MarkedListingPhoto: View {
        @Environment(\.studioColors) private var colors
        let photo: URL
        let subjects: PhotoSubjects
        let kept: Set<Int>
        /// A click, in shares of the photo's width and height.
        let toggleAt: (Double, Double) -> Void
        let toggle: (Int) -> Void

        private static let droppedOpacity = 0.4

        var body: some View {
            DecodedListingImage(file: photo) { image in
                picture(image)
                    .opacity(Self.droppedOpacity)
                    .overlay { picture(image).mask { parts { isKept in if isKept { Rectangle() } } } }
                    // A product photo's white ground would have no edge on a light sheet.
                    .border(colors.border)
                    .overlay {
                        parts { isKept in
                            RoundedRectangle(cornerRadius: 3)
                                .strokeBorder(isKept ? colors.accent : Color.secondary, lineWidth: isKept ? 3 : 1)
                        }
                    }
                    .overlay {
                        GeometryReader { proxy in
                            Color.clear.contentShape(Rectangle())
                                .onTapGesture { point in
                                    toggleAt(point.x / proxy.size.width, point.y / proxy.size.height)
                                }
                        }
                    }
            }
            .help("Click a part to keep or drop it")
            .accessibilityRepresentation {
                VStack {
                    ForEach(subjects.numbers, id: \.self) { number in
                        Toggle(
                            "Part \(number)",
                            isOn: Binding(get: { kept.contains(number) }, set: { _ in toggle(number) }))
                    }
                }
            }
        }

        private func picture(_ image: CGImage) -> some View {
            Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
        }

        /// `content` over each part's box, given whether the part is kept.
        private func parts<Mark: View>(@ViewBuilder _ content: @escaping (Bool) -> Mark) -> some View {
            GeometryReader { proxy in
                ForEach(subjects.subjects, id: \.number) { part in
                    content(kept.contains(part.number))
                        .frame(width: part.width * proxy.size.width, height: part.height * proxy.size.height)
                        .offset(x: part.x * proxy.size.width, y: part.y * proxy.size.height)
                }
            }
        }
    }

    /// The prepared image on white, as it is sent.
    private struct PreparedListingImage: View {
        @Environment(\.studioColors) private var colors
        let file: URL
        /// Told the file once it is drawn, or `false` when it cannot be decoded.
        let report: (URL, Bool) -> Void

        var body: some View {
            DecodedListingImage(file: file, report: report) { image in
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                    .background(.white)
                    .border(colors.border)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("The photo to generate from")
        }
    }

    /// An image file decoded upright off the main actor and drawn at most `previewHeight` tall; the last one stays
    /// until the next is decoded.
    private struct DecodedListingImage<Content: View>: View {
        let file: URL
        var report: (URL, Bool) -> Void = { _, _ in }
        @ViewBuilder let content: (CGImage) -> Content
        @State private var image: CGImage?

        /// The longest side decoded, in pixels: enough for the column's width at 2x.
        private nonisolated static var maximumPixels: Int { 640 }

        var body: some View {
            Group {
                if let image {
                    content(image)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: previewHeight)
            .task(id: file) {
                let file = file
                let decoded = await Task.detached(priority: .userInitiated) {
                    StylePhotoImages.decode(file, maximumPixels: Self.maximumPixels)
                }.value
                guard !Task.isCancelled else { return }
                image = decoded
                report(file, decoded != nil)
            }
        }
    }
#endif
