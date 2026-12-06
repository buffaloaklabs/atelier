#if os(macOS)
    import AppKit
    import AtelierStudio
    import SwiftUI
    import UniformTypeIdentifiers

    /// The sidebar's IMPORTS, below PIECES (decision 363): each import's source, an icon for its kind, its date and
    /// how many of its rooms were added; + and File > Import… choose a file. A click shows the import.
    struct ImportsSection: View {
        @Bindable var model: StudioModel

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text("Imports")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        ImportPanel.run(model)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!model.canImport)
                    .help("Import a MagicPlan plan.xml, its folder, or a capture file.")
                }
                .padding(.horizontal, 8)
                .padding(.top, 14)
                .padding(.bottom, 4)
                if model.isReadingImport {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Reading…").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                }
                ForEach(model.imports, id: \.id) { record in
                    ImportRow(record: record, isSelected: model.importReview?.record.id == record.id)
                        .contentShape(Rectangle())
                        .onTapGesture { model.openImport(record.id) }
                }
                ForEach(model.importProblems, id: \.self) { problem in
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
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
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 5).fill(isSelected ? Color.accentColor : Color.clear))
        }
    }

    /// The open panel for File > Import… and the IMPORTS section's +: a `plan.xml`, a folder holding one, or a capture
    /// `.json`.
    enum ImportPanel {
        @MainActor static func run(_ model: StudioModel) {
            guard model.canImport else { return }
            let panel = NSOpenPanel()
            panel.title = "Import"
            panel.message = "Choose a MagicPlan plan.xml, the folder holding it, or a capture file."
            panel.canChooseFiles = true
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.allowedContentTypes = [.xml, .json, .folder]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            Task { await model.importFile(at: url) }
        }
    }
#endif
