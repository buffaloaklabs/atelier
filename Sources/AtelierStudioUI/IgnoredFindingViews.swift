#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// A part of the inspector a screenshot launch can scroll to (decision 1415).
    enum InspectorSection: Hashable, Sendable {
        case findings, ignored, history
    }

    /// The question Ignore… asks, anchored to the finding's line (decision 1413): what will be ignored, what that does,
    /// an optional note, Cancel and Ignore.
    struct IgnorePopover: View {
        let model: StudioModel
        let request: StudioModel.IgnoreRequest
        @State private var note: String
        @FocusState private var noteFocused: Bool
        @Environment(\.studioColors) private var colors

        init(model: StudioModel, request: StudioModel.IgnoreRequest) {
            self.model = model
            self.request = request
            _note = State(initialValue: request.note)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Text(model.itemNames.naming(IgnoredFindingText.popoverTitle(request.finding)))
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(IgnoredFindingText.popoverBody)
                    .font(.callout)
                    .foregroundStyle(colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("Note", text: $note, prompt: Text(IgnoredFindingText.notePlaceholder), axis: .vertical)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(2...5)
                    .accessibilityLabel("Note")
                    .focused($noteFocused)
                    // Return in the field submits it and never reaches the default button; Option-Return adds a line.
                    .onSubmit(ignore)
                    // Cut here, where the owner sees it, rather than when the ignore is made.
                    .onChange(of: note) { _, text in
                        let capped = Self.capped(text)
                        if capped != text { note = capped }
                    }
                HStack {
                    Spacer()
                    Button("Cancel") { model.ignoreRequest = nil }
                        .keyboardShortcut(.cancelAction)
                    Button("Ignore", action: ignore)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(14)
            .frame(width: 300)
            .onAppear { noteFocused = true }
        }

        /// Ignores the finding once, though both the field and the button may ask.
        private func ignore() {
            guard model.ignoreRequest == request else { return }
            let note = note
            model.ignoreRequest = nil
            Task { await model.ignoreFinding(request.identity, note: note) }
        }

        /// The note's first `IgnoredFinding.maximumNoteLength` characters, all an ignore keeps.
        static func capped(_ note: String) -> String {
            String(note.prefix(IgnoredFinding.maximumNoteLength))
        }
    }

    /// Offers Ignore… on a finding's line: a context menu item, an accessibility action, with `showsButton` a small
    /// button while the pointer is over the line, and the popover anchored to it. Nothing is offered on a finding the
    /// last edit removed, one that cannot be ignored, or while the layout cannot be edited, as during a drag.
    struct IgnoreOffer: ViewModifier {
        let model: StudioModel
        /// The line's finding, as the report has it now in `after`, and its identity there.
        let change: ReportDelta.FindingChange
        var showsButton = false
        @State private var isHovered = false
        /// Whether Tab has reached the button, which then shows as under the pointer (decision 1715).
        @FocusState private var isFocused: Bool
        @Environment(\.studioColors) private var colors

        /// The finding to offer, or `nil` for none.
        static func offered(_ finding: RuleFinding?, model: StudioModel) -> RuleFinding? {
            guard let finding, model.canIgnoreFindings, IgnoredFindingText.canIgnore(finding) else { return nil }
            return finding
        }

        func body(content: Content) -> some View {
            let finding = change.after
            let offered = Self.offered(finding, model: model) != nil
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                content
                if showsButton, let finding, IgnoredFindingText.canIgnore(finding) {
                    // Its place is kept while hidden, during a drag too, so the line does not wrap again under the
                    // pointer. A finding that cannot be ignored keeps no place for it.
                    Button {
                        model.requestIgnore(change.identity)
                    } label: {
                        // The symbol hides, not the button, so Tab still stops at it.
                        Image(systemName: "eye.slash").font(.system(size: 11))
                            .opacity(offered && (isHovered || isFocused) ? 1 : 0)
                    }
                    .focused($isFocused)
                    .buttonStyle(.borderless)
                    .foregroundStyle(colors.secondaryText)
                    .help("Ignore this finding")
                    .accessibilityHidden(true)
                    .disabled(!offered)
                }
            }
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .contextMenu {
                if offered {
                    Button("Ignore…") { model.requestIgnore(change.identity) }
                }
            }
            .accessibilityActions {
                if offered {
                    Button("Ignore…") { model.requestIgnore(change.identity) }
                }
            }
            .popover(isPresented: isAsking, arrowEdge: .leading) {
                if let request = model.ignoreRequest {
                    IgnorePopover(model: model, request: request)
                }
            }
        }

        static func isAsking(about identity: FindingIdentity?, model: StudioModel) -> Bool {
            identity != nil && model.ignoreRequest?.identity == identity
        }

        /// Ends this line's request alone: a popover's dismissal can be reported after another line has opened its own.
        static func dismiss(_ identity: FindingIdentity?, model: StudioModel) {
            if isAsking(about: identity, model: model) { model.ignoreRequest = nil }
        }

        private var isAsking: Binding<Bool> {
            Binding(
                get: { Self.isAsking(about: change.identity, model: model) },
                set: { if !$0 { Self.dismiss(change.identity, model: model) } })
        }
    }

    /// The Ignored group under the passing fold (decision 1413): collapsed, "Ignored (2)", one row per ignore the layout
    /// holds, each with Restore. Nothing with no ignores.
    struct IgnoredGroup: View {
        @Bindable var model: StudioModel
        @Environment(\.studioColors) private var colors

        var body: some View {
            let rows = model.ignoredRows
            if !rows.isEmpty {
                DisclosureGroup(isExpanded: $model.showsIgnoredFindings) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(rows) { row in
                            IgnoredRow(model: model, row: row)
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text(IgnoredFindingText.groupTitle(count: rows.count))
                        .font(.callout)
                        .foregroundStyle(colors.secondaryText)
                }
            }
        }
    }

    /// One ignored finding: its rule, what it is about, its value now and the day it was ignored, how it got worse when
    /// it did, the owner's note, and Restore.
    private struct IgnoredRow: View {
        let model: StudioModel
        let row: IgnoredFindingRow
        @Environment(\.studioColors) private var colors

        var body: some View {
            let name = InspectorText.ruleName(row.id.ruleID)
            let subject = model.itemNames.naming(IgnoredFindingText.subject(row.ignore))
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "eye.slash")
                    .foregroundStyle(colors.secondaryText)
                    .frame(width: 14)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.callout)
                        .foregroundStyle(colors.text)
                    Text(subject)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(colors.secondaryText)
                    Text(IgnoredFindingText.detail(row))
                        .font(.system(size: 12))
                        .foregroundStyle(colors.secondaryText)
                    if case .worse(let reason) = row.state {
                        Text(InspectorText.worse(reason))
                            .font(.system(size: 12))
                            .foregroundStyle(colors.soft)
                    }
                    if let note = row.ignore.note {
                        Text("“\(note)”")
                            .font(.system(size: 12))
                            .italic()
                            .foregroundStyle(colors.secondaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("Restore") { Task { await model.restoreFinding(row.id) } }
                    .controlSize(.small)
                    .disabled(!model.canIgnoreFindings)
                    .help("Count this finding again")
                    .accessibilityLabel("Restore \(name), \(subject)")
            }
        }
    }
#endif
