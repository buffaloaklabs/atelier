#if os(macOS)
    import AppKit
    import AtelierStudio
    import SwiftUI
    import UniformTypeIdentifiers

    /// The sidebar's IMPORTS, below PIECES (decision 363): each import's source, an icon for its kind, its date and
    /// how many of its rooms were added; + and File > Import… choose a file. A click shows the import.
    struct ImportsSection: View {
        @Bindable var model: StudioModel
        @Environment(\.studioColors) private var colors

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                SectionHeading("Imports") {
                    Button {
                        ImportPanel.run(model)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(colors.accent)
                    .disabled(!model.canImport)
                    .help(ImportText.addHelp)
                    .accessibilityLabel("Import…")
                }
                .padding(.horizontal, 8)
                .padding(.top, 14)
                .padding(.bottom, 8)
                if model.isReadingImport {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Reading…").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                }
                ForEach(model.imports, id: \.id) { record in
                    ImportRow(record: record, isSelected: model.importReview?.record.id == record.id)
                        .rowButton(isSelected: model.importReview?.record.id == record.id) {
                            model.openImport(record.id)
                        }
                }
                ForEach(model.importProblems, id: \.words) { problem in
                    Label(problem.words, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .help([problem.words, problem.detail].compactMap(\.self).joined(separator: "\n\n"))
                        .padding(.horizontal, 8)
                }
                if model.imports.isEmpty && model.importProblems.isEmpty && !model.isReadingImport {
                    Text("None yet")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                }
            }
        }
    }

    private struct ImportRow: View {
        let record: ImportRecord
        let isSelected: Bool
        @Environment(\.studioColors) private var colors

        var body: some View {
            HStack(alignment: .top) {
                Image(systemName: record.kind == .magicPlan ? "doc.text" : "camera.viewfinder")
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(record.sourceName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(record.importedAt.formatted(date: .abbreviated, time: .omitted)) · \(record.progress)")
                        .font(.caption)
                        .foregroundStyle(isSelected ? colors.selectionSecondaryText : colors.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? colors.selectionText : colors.text)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(isSelected ? colors.selection : Color.clear))
        }
    }

    /// The open panel for File > Import… and the IMPORTS section's +: a `plan.xml`, a folder holding one, or a capture
    /// `.json`. Also a room's Update from a Newer Plan…, which takes no capture (decision 2060).
    enum ImportPanel {
        @MainActor static func run(_ model: StudioModel, updating slug: String? = nil) {
            guard model.canImport else { return }
            let panel = NSOpenPanel()
            panel.title = "Import"
            panel.message = slug.map { ImportText.updatePanel(model.roomName($0)) } ?? ImportText.panel
            panel.canChooseFiles = true
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.allowedContentTypes = slug == nil ? [.xml, .json, .folder] : [.xml, .folder]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            Task { await model.importFile(at: url, updating: slug) }
        }
    }

    /// The folder panels of File > Move House to Folder… and Open House Folder… (decision 755).
    enum HouseFolderPanel {
        /// An empty folder for the house, which the panel can make. With Drawing Room's iCloud Drive folder available,
        /// the panel opens inside a new `House` folder there, which Move House picks as it stands; a folder made for the
        /// panel and not chosen is removed (decision 810).
        @MainActor static func move(_ model: StudioModel) {
            guard model.canSwitchHouse else { return }
            Task { @MainActor in
                let start = await model.moveHousePanelStart()
                guard model.canSwitchHouse else {
                    start.finish(chosen: nil)
                    return
                }
                let panel = NSOpenPanel()
                panel.title = "Move House to Folder"
                panel.message =
                    start.directory != nil
                    ? "Move House puts the house in the folder shown, in iCloud Drive > Drawing Room, which you can "
                        + "share from Finder. Or choose another empty folder. The old folder is left for you to delete."
                    : "Choose an empty folder for the house, such as one shared in iCloud Drive. The house is copied "
                        + "there, and its old folder is left for you to delete."
                panel.prompt = "Move House"
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.canCreateDirectories = true
                panel.allowsMultipleSelection = false
                if let directory = start.directory { panel.directoryURL = directory }
                let chosen = panel.runModal() == .OK ? panel.url : nil
                start.finish(chosen: chosen)
                guard let chosen else { return }
                await model.moveHouse(to: chosen)
            }
        }

        /// A folder holding a house, such as one another Mac shares in iCloud Drive.
        @MainActor static func open(_ model: StudioModel) {
            guard model.canSwitchHouse, let url = chooseHouse() else { return }
            Task { await model.openHouseFolder(url) }
        }

        /// The folder Open House Folder… and the unavailable house's Choose Folder… pick; `nil` when canceled.
        @MainActor static func chooseHouse() -> URL? {
            let panel = NSOpenPanel()
            panel.title = "Open House Folder"
            panel.message = "Choose a folder holding a house, such as one shared with you in iCloud Drive."
            panel.prompt = "Open House"
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = false
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK else { return nil }
            return panel.url
        }
    }
#endif
