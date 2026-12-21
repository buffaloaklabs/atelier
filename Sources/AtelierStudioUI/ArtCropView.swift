#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI
    import UniformTypeIdentifiers

    /// The piece sheet's wall art crop (decision 1198): the chosen photo fitted whole, the crop boxed with the photo
    /// outside it dimmed and a handle at each corner (`CropBox` over `TileCropGeometry`), the finding's words, the
    /// crop's size in pixels and its share of the photo, the size and aspect notes, a row of the photos when there
    /// are several, and Remove; another photo dropped or pasted on it replaces the photo (decision 1199). Nothing is
    /// stored until the sheet is saved.
    struct ArtCropView: View {
        @Bindable var model: StudioModel
        let art: ArtCropState
        let isEnabled: Bool
        @Environment(\.studioColors) private var colors
        @State private var isTargeted = false

        /// The photo's area, in points.
        static let photoSize = CGSize(width: 300, height: 240)
        static let thumbnailSide: CGFloat = 44
        private static let space = "art-crop"

        private var candidate: ArtCandidate { art.candidates[art.chosen] }
        private var pixelSize: (width: Int, height: Int) {
            (candidate.prepared.pixelWidth, candidate.prepared.pixelHeight)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                photo
                    .frame(width: Self.photoSize.width, height: Self.photoSize.height)
                if let line = model.pieceSheetArtFindingLine {
                    note(line, color: colors.secondaryText)
                }
                if let line = model.pieceSheetArtCropLine {
                    note(line, color: colors.secondaryText)
                }
                if let line = model.pieceSheetArtSizeNote {
                    note(line, color: colors.soft)
                }
                if let line = model.pieceSheetArtAspectNote {
                    Label(line, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(colors.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if art.candidates.count > 1 { candidates }
                HStack {
                    Spacer()
                    Button("Remove", role: .destructive) { model.removePieceSheetArt() }
                        .controlSize(.small)
                        .disabled(!isEnabled)
                }
            }
        }

        private func enter(_ source: SurfaceImageSource) {
            Task { await model.setPieceSheetImage(from: source) }
        }

        private func note(_ text: String, color: Color) -> some View {
            Text(text)
                .font(.caption)
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
        }

        private var photo: some View {
            GeometryReader { proxy in
                let geometry = TileCropGeometry(
                    imageSize: pixelSize, viewSize: (Double(proxy.size.width), Double(proxy.size.height)))
                ZStack(alignment: .topLeading) {
                    if let image = model.pieceSheetArtPreview {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .interpolation(.medium)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    } else {
                        ProgressView().controlSize(.small)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                    ArtCropMarks(crop: art.crop, geometry: geometry, pixelSize: pixelSize)
                    if isEnabled {
                        CropBox(crop: art.crop, geometry: geometry, space: Self.space) {
                            model.dragPieceSheetArtCrop($0)
                        }
                    }
                }
                .coordinateSpace(name: Self.space)
            }
            .background(colors.border.opacity(isTargeted ? 0.5 : 0.2))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            // Another photo dropped or pasted replaces this one, read and cropped afresh (decision 1199).
            .focusable(isEnabled)
            .onPasteCommand(of: [.fileURL, .png, .tiff, .image]) { _ in
                guard isEnabled, let source = SurfaceImageControl.source(from: .general) else { return }
                enter(source)
            }
            .onDrop(of: [.fileURL, .image], isTargeted: $isTargeted) { providers in
                guard isEnabled else { return false }
                return SurfaceImageControl.load(providers) { enter($0) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("The artwork's photo with its crop")
        }

        private var candidates: some View {
            let thumbnails = model.pieceSheetArtThumbnails
            return ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(art.candidates.indices, id: \.self) { index in
                        Button {
                            model.choosePieceSheetArt(index)
                        } label: {
                            ZStack {
                                RoundedRectangle(cornerRadius: 4).fill(colors.border.opacity(0.2))
                                if thumbnails.count == art.candidates.count {
                                    Image(decorative: thumbnails[index], scale: 1)
                                        .resizable()
                                        .aspectRatio(contentMode: .fit)
                                }
                            }
                            .frame(width: Self.thumbnailSide, height: Self.thumbnailSide)
                            .overlay {
                                RoundedRectangle(cornerRadius: 4)
                                    .strokeBorder(
                                        index == art.chosen ? colors.accent : colors.border,
                                        lineWidth: index == art.chosen ? 2 : 1)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(!isEnabled)
                        .accessibilityLabel("Photo \(index + 1) of \(art.candidates.count)")
                        .accessibilityAddTraits(index == art.chosen ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    /// The crop's box, with the photo outside it dimmed, drawn over a fitted photo.
    struct ArtCropMarks: View {
        let crop: SurfaceTile.PixelRect
        let geometry: TileCropGeometry
        let pixelSize: (width: Int, height: Int)
        @Environment(\.studioColors) private var colors

        var body: some View {
            let rect = geometry.viewRect(of: crop)
            let box = CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
            let whole = geometry.viewRect(
                of: SurfaceTile.PixelRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height))
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.addRect(CGRect(x: whole.x, y: whole.y, width: whole.width, height: whole.height))
                    path.addRect(box)
                }
                .fill(colors.scrim, style: FillStyle(eoFill: true))
                Path { $0.addRect(box) }
                    .stroke(colors.accent, lineWidth: 2)
            }
            .allowsHitTesting(false)
        }
    }
#endif
