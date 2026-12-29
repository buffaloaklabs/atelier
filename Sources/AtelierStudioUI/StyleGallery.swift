#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The style gallery, a sheet off the inspector's Style row and the Layout menu's Style submenu (decision 289): one
    /// row for None and one per playbook profile, each with its name, the layout's fit to it in the style fit header's
    /// words, and up to three photos of the style in the room's type, which open larger on a click. Choosing a row is
    /// the picker's undoable "Change Style". With no photos it draws placeholders and says where the photos go.
    struct StyleGallery: View {
        @Bindable var model: StudioModel

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 10)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            noneRow
                                .id(nil as String?)
                            ForEach(model.styleChoices, id: \.id) { profile in
                                Divider()
                                StyleGalleryRow(
                                    model: model, title: PieceStyleText.title(of: profile, starts: true),
                                    profileID: profile.id,
                                    fitLine: model.galleryFitLine(for: profile.id),
                                    selection: model.galleryPhotos(for: profile.id)
                                )
                                .id(profile.id as String?)
                            }
                            if let id = model.activeStyleID, !model.styleChoices.contains(where: { $0.id == id }) {
                                Divider()
                                StyleGalleryRow(
                                    model: model, title: model.activeStyleName, profileID: id,
                                    fitLine: "not one of the playbook's styles", selection: nil
                                )
                                .id(id as String?)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    // With sixteen styles the layout's own is often below the fold, so it opens scrolled to it
                    // (decision 851).
                    .onAppear {
                        // A layout with no style opens on the style its pieces are closest to (decision 1066).
                        proxy.scrollTo(model.activeStyleID ?? model.closestStyleID, anchor: .center)
                    }
                }
                Divider()
                HStack {
                    Text("Choosing a style is one step you can undo.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Done") { model.closeStyleGallery() }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .frame(width: 780)
            .sheetHeight(640)
            .onChange(of: model.session?.layout) { model.prepareGallery() }
        }

        private var header: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text("Styles")
                    .font(.title2.weight(.semibold))
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                // The style the placed pieces are closest to, or why none is marked (decision 1066).
                if let line = model.piecesStyleLine ?? model.piecesStyleEmptyReason {
                    Label(line, systemImage: "sofa")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let line = libraryLine {
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let problems = model.photoLibrary?.problems, !problems.isEmpty {
                    Label(
                        problems.count == 1
                            ? "1 photo in the index could not be shown."
                            : "\(problems.count) photos in the index could not be shown.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(problems.map(\.description).joined(separator: "\n"))
                }
            }
        }

        /// "Photos of each style in a bedroom", or the living room's stand-in for an other or unset room.
        private var subtitle: String {
            let roomType = model.activeRoomType ?? .unspecified
            let shown = StylePhotoSelection.photoRoomType(for: roomType)
            let words = RoomTypeText.name(shown).lowercased()
            if shown != roomType {
                return "This room's type is \(RoomTypeText.name(roomType).lowercased()), so the photos are living "
                    + "room photos."
            }
            return "Photos of each style in a \(words), with how this layout fits it."
        }

        /// The one line about the library: where the photos go when there are none, or why the index cannot be read.
        private var libraryLine: String? {
            if let error = model.photoLibraryError { return error }
            guard model.photoLibrary?.isEmpty ?? true else { return nil }
            return "No style photos yet. They go in \(model.photoLibraryURL.path)."
        }

        private var noneRow: some View {
            let isCurrent = model.activeStyleID == nil
            return HStack(alignment: .center, spacing: 16) {
                StyleGalleryChoice(
                    model: model, title: "None", profileID: nil, isCurrent: isCurrent,
                    fitLine: "judged by the rules alone")
                Text("No style: no targets, and no finding deferred.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, 12)
        }
    }

    /// One style: its name and choice on the left, its photos on the right.
    struct StyleGalleryRow: View {
        @Bindable var model: StudioModel
        let title: String
        let profileID: String
        let fitLine: String
        /// `nil` for a style the playbook does not hold, which has no photos.
        let selection: StylePhotoSelection?

        var body: some View {
            HStack(alignment: .top, spacing: 16) {
                StyleGalleryChoice(
                    model: model, title: title, profileID: profileID, isCurrent: model.activeStyleID == profileID,
                    fitLine: fitLine)
                if let selection {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(0..<StylePhotoLibrary.photosPerStyle, id: \.self) { index in
                                if index < selection.photos.count {
                                    StylePhotoThumbnail(
                                        images: model.photoImages, photo: selection.photos[index], style: title)
                                } else {
                                    StylePhotoPlaceholder(
                                        help: "No photo of \(title) in a "
                                            + "\(RoomTypeText.name(selection.roomType).lowercased()) yet")
                                }
                            }
                        }
                        if let label = selection.fallbackLabel, !selection.photos.isEmpty {
                            Text(label)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 12)
        }
    }

    /// A style's name, the layout's fit to it, and the button that chooses it, or a mark when it is the layout's.
    struct StyleGalleryChoice: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let title: String
        let profileID: String?
        let isCurrent: Bool
        let fitLine: String

        /// "Closest to your pieces" or "Also close" on the profiles the placed pieces are closest to (decision 1066).
        private var badge: String? {
            guard let profileID else { return nil }
            if profileID == model.closestStyleID { return PieceStyleText.closestBadge }
            if profileID == model.runnerUpStyleID {
                // An exact tie is marked as one (decision 1070).
                return model.piecesStyle?.isTie == true ? PieceStyleText.closestBadge : PieceStyleText.runnerUpBadge
            }
            return nil
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                if let badge {
                    PiecesStyleBadge(text: badge)
                        .help(model.piecesStyle.map { PieceStyleText.basis($0).capitalizedFirst } ?? "")
                }
                Text(fitLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if isCurrent {
                    Label("Current style", systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(colors.accent)
                        .padding(.top, 2)
                } else {
                    Button("Use This Style") { Task { await model.chooseGalleryStyle(profileID) } }
                        .controlSize(.small)
                        .disabled(!model.canChangeStyle)
                        .padding(.top, 2)
                }
            }
            .frame(width: 190, alignment: .leading)
        }
    }

    /// The pill marking a style the placed pieces are closest to, in the accent color (decision 1066).
    struct PiecesStyleBadge: View {
        @Environment(\.studioColors) private var colors
        let text: String

        var body: some View {
            Label(text, systemImage: "sofa.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(colors.accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .lineLimit(1)
                .fixedSize()
                .background(Capsule(style: .circular).fill(colors.accent.opacity(0.14)))
                .overlay(Capsule(style: .circular).strokeBorder(colors.accent.opacity(0.45), lineWidth: 1))
        }
    }

    extension String {
        /// The string with its first letter capitalized.
        var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    }

    /// A photo's thumbnail with its credit under it; a click opens it larger, with the credit and its source page.
    struct StylePhotoThumbnail: View {
        let images: StylePhotoImages
        let photo: StylePhoto
        /// The style it shows, for VoiceOver (decision 1708).
        let style: String
        @State private var showsLarge = false

        static func spokenLabel(style: String, credit: String) -> String { "Photo of \(style), \(credit)" }

        static let size = CGSize(width: 160, height: 110)

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                Button {
                    showsLarge = true
                } label: {
                    picture
                }
                .buttonStyle(.plain)
                .help("\(photo.credit). Click to see it larger.")
                .accessibilityLabel(Self.spokenLabel(style: style, credit: photo.credit))
                .popover(isPresented: $showsLarge, arrowEdge: .bottom) {
                    StylePhotoLarge(images: images, photo: photo, style: style)
                }
                Text(photo.photographer ?? photo.license)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .frame(width: StylePhotoThumbnail.size.width, alignment: .leading)
                    .help(photo.credit)
            }
            .task(id: photo.url) { await images.loadThumbnail(photo.url) }
        }

        @ViewBuilder
        private var picture: some View {
            if let image = images.thumbnails[photo.url] {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .croppedThumbnail(
                        width: StylePhotoThumbnail.size.width, height: StylePhotoThumbnail.size.height, cornerRadius: 6)
            } else if images.failed.contains(photo.url) {
                StylePhotoPlaceholder(help: "\(photo.file) could not be read", systemImage: "exclamationmark.triangle")
            } else {
                RoundedRectangle(cornerRadius: 6)
                    .fill(.quaternary)
                    .frame(width: StylePhotoThumbnail.size.width, height: StylePhotoThumbnail.size.height)
                    .overlay { ProgressView().controlSize(.small) }
            }
        }
    }

    /// A photo at its larger size, with its credit and a link to the page it came from.
    struct StylePhotoLarge: View {
        let images: StylePhotoImages
        let photo: StylePhoto
        let style: String

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Group {
                    if let image = images.larges[photo.url] {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .accessibilityLabel(StylePhotoThumbnail.spokenLabel(style: style, credit: photo.credit))
                    } else if images.failed.contains(photo.url) {
                        Text("\(photo.file) could not be read.")
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                    }
                }
                .frame(width: 720, height: 480)
                HStack {
                    Text(photo.credit)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Spacer()
                    if let page = photo.sourcePage {
                        Button("Open Source Page") { NSWorkspace.shared.open(page) }
                            .help(page.absoluteString)
                    }
                }
            }
            .padding(12)
            .task(id: photo.url) { await images.loadLarge(photo.url) }
        }
    }

    /// Where a photo would go: a dashed frame with a photo symbol.
    struct StylePhotoPlaceholder: View {
        let help: String
        var systemImage = "photo"

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(.tertiary)
                    .frame(width: StylePhotoThumbnail.size.width, height: StylePhotoThumbnail.size.height)
                    .overlay {
                        Image(systemName: systemImage)
                            .font(.title2)
                            .foregroundStyle(.tertiary)
                    }
                    .help(help)
                Text(" ")
                    .font(.caption2)
            }
        }
    }
#endif
