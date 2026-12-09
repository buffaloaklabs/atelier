#if os(macOS)
    import AppKit
    import AtelierStudio
    import SpatialPreview
    import SwiftUI
    import UniformTypeIdentifiers
    import _SpatialPreview_SwiftUI

    /// The Send to Vision Pro sheet (decisions 392 to 394): the invalid question first when the layout fails a hard rule;
    /// then where the file is, with Show in Finder and Open in Quick Look; the Ceiling and See-through walls toggles,
    /// which write and send again; the export's notes; and where the send went, or Choose Vision Pro… and AirDrop when it
    /// reached no headset. What the headset shows after a send is not described until the owner's device check says
    /// (decision 395).
    struct SendSheet: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let state: StudioModel.SendState

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                Text("Send to Vision Pro").font(.title2.weight(.semibold))
                Text("\(state.roomSlug) · \(state.variant)").foregroundStyle(.secondary)
                if case .confirmingInvalid(let summary) = state.phase {
                    question(summary)
                } else {
                    if let banner = state.invalidBanner {
                        Label(banner, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(colors.hard)
                    }
                    outcome
                    if let file = state.file { fileRow(file) }
                    toggles
                    if !state.notes.isEmpty { notes }
                    HStack {
                        Spacer()
                        if state.phase == .sending {
                            // The send can always be ended (decision 397).
                            Button("Cancel", role: .cancel) { model.cancelSend() }
                                .keyboardShortcut(.cancelAction)
                        } else {
                            Button("Done") { model.dismissSend() }
                                .keyboardShortcut(.defaultAction)
                                .disabled(state.isBusy)
                        }
                    }
                }
            }
            .padding(20)
            .frame(width: 520, alignment: .leading)
            // Only with the live sender, so tests and screenshots never host the system's picker (decision 393). The
            // picker draws its device list where it is placed, with no background of its own, so it gets a sheet of its
            // own rather than being laid over this one.
            .sheet(isPresented: model.usesSystemPicker ? $model.showsDevicePicker : .constant(false)) {
                DevicePickerSheet(model: model)
            }
        }

        private func question(_ summary: String) -> some View {
            VStack(alignment: .leading, spacing: 12) {
                Label("This layout \(summary). Send it anyway?", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(colors.hard)
                    .fixedSize(horizontal: false, vertical: true)
                Text("It is not finished until every hard rule passes; seeing it at full size can help show why.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { model.dismissSend() }
                        .keyboardShortcut(.cancelAction)
                    Button("Send Anyway") { Task { await model.sendAnyway() } }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }

        @ViewBuilder
        private var outcome: some View {
            switch state.phase {
            case .confirmingInvalid: EmptyView()
            case .exporting:
                ProgressView { Text("Writing the file…") }.progressViewStyle(.linear)
            case .exportFailed(let words):
                Label("The file could not be written.", systemImage: "xmark.octagon.fill").foregroundStyle(colors.hard)
                Text(words).foregroundStyle(.secondary).textSelection(.enabled)
            case .sending:
                ProgressView { Text("Sending to Vision Pro…") }.progressViewStyle(.linear)
            case .sent(let result):
                Label("Sent to \(result.device).", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(colors.done)
                    .font(.headline)
                Text(SendSheetText.sentDetail(result))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .noHeadset:
                Label(SendSheetText.noHeadset, systemImage: "exclamationmark.circle")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                elsewhere
            case .canceled:
                Label(SendSheetText.canceled, systemImage: "xmark.circle")
                    .font(.headline)
                elsewhere
            case .failed(let words):
                Label("The room could not be sent.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(colors.soft)
                    .font(.headline)
                Text(words).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                elsewhere
            }
        }

        /// Choose Vision Pro…, and AirDrop as the way that always works.
        private var elsewhere: some View {
            HStack(spacing: 10) {
                Button("Choose Vision Pro…") { Task { await model.chooseVisionPro() } }
                Text("or AirDrop the file from Finder.").foregroundStyle(.secondary)
            }
        }

        private func fileRow(_ file: URL) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(file.path)
                    .font(.callout.monospaced())
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    Button("Open in Quick Look") { model.quickLookURL = file }
                }
            }
        }

        private var toggles: some View {
            HStack(spacing: 20) {
                Toggle(
                    "Ceiling",
                    isOn: Binding(
                        get: { state.includeCeiling },
                        set: { on in Task { await model.setSendOptions(includeCeiling: on) } }))
                Toggle(
                    "See-through walls",
                    isOn: Binding(
                        get: { state.seeThroughWalls },
                        set: { on in Task { await model.setSendOptions(seeThroughWalls: on) } }))
            }
            .toggleStyle(.checkbox)
            .disabled(state.isBusy)
        }

        private var notes: some View {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(state.notes, id: \.self) { note in
                    Label(note, systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Choose Vision Pro…: the system's device picker in a sheet over the Send sheet, with Cancel, since the picker
    /// itself offers none (decision 393).
    struct DevicePickerSheet: View {
        @Bindable var model: StudioModel

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Choose Vision Pro").font(.title3.weight(.semibold))
                SpatialPreviewDevicePicker(isPresented: $model.showsDevicePicker) { endpoint in
                    Task {
                        await model.send(to: PickedDevice(description: endpoint.description, endpoint: endpoint))
                    }
                }
                .frame(minWidth: 360, minHeight: 240)
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { model.showsDevicePicker = false }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(20)
        }
    }

    /// File > Export USDZ…: the invalid question first, as the Send sheet asks it (ruling 15), then a save panel named
    /// `<room-slug>-<variant>.usdz` (decision 392).
    enum ExportPanel {
        @MainActor static func run(_ model: StudioModel) {
            guard model.canSend, let session = model.session, let room = model.selectedRoom else { return }
            if let summary = VisionExport.invalidSummary(session.report) {
                let alert = NSAlert()
                alert.messageText = "This layout \(summary). Export it anyway?"
                alert.informativeText =
                    "It is not finished until every hard rule passes; seeing it at full size can help show why."
                alert.addButton(withTitle: "Export Anyway")
                alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }
            let panel = NSSavePanel()
            panel.title = "Export USDZ"
            panel.message = "The layout as it stands, at true scale, for Quick Look and Apple Vision Pro."
            panel.allowedContentTypes = [.usdz]
            panel.nameFieldStringValue = VisionExport.suggestedFileName(roomSlug: room, variant: session.variant)
            guard panel.runModal() == .OK, let url = panel.url else { return }
            Task { await model.exportUSDZ(to: url) }
        }
    }

    /// The Send sheet's words, apart from the view so tests read them.
    enum SendSheetText {
        /// No remembered Vision Pro answered and none runs Mac Virtual Display.
        static let noHeadset = "No Vision Pro is connected through Mac Virtual Display, and none has been chosen."

        /// After Cancel.
        static let canceled = "The send was canceled."

        /// Under "Sent to …": the route in words and what Drawing Room does with the session. Provisional until the
        /// owner's device check says whether the room stays in the headset after the session closes (decision 395).
        static func sentDetail(_ result: SendResult) -> String {
            "Sent as a \(result.route.words). Drawing Room keeps the session open until you send again, close the "
                + "window or quit."
        }
    }
#endif
