#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// Settings' Catalogs pane (decision 950): the installed catalog plugins, each with its terms in words, its last
    /// run and what it still needs, and Install…, Run, the owner's tightenings, its settings and Remove…. Every word is
    /// formatted in `AtelierStudio`; this view only lays them out. A secret is typed into a secure field, handed to the
    /// secret store and emptied; it is never read back or shown.
    struct CatalogsView: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: CatalogsModel
        @State private var address = ""
        @State private var entries: [String: String] = [:]
        @State private var secretEntries: [String: String] = [:]

        var body: some View {
            Form {
                if let row = model.removal { removalSection(row) }
                if let question = model.tighteningQuestion { tighteningSection(question) }
                installSection
                if model.rows.isEmpty {
                    Section {
                        Text(
                            "No catalog plugins are installed. A plugin turns a merchant's feed into products Suggest… can offer."
                        )
                        .foregroundStyle(.secondary)
                    }
                }
                ForEach(model.rows) { row in plugin(row) }
                if let problem = model.problem {
                    Section {
                        Text(problem).font(.callout).foregroundStyle(colors.hard)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let removed = model.removed {
                    Section { Text(removed).font(.callout).foregroundStyle(.secondary) }
                }
            }
            .formStyle(.grouped)
            // A grouped form draws its fields with no box, so they do not look like fields. A field with its label sits
            // high beside a button when the two are centered, so those rows align on their text.
            .textFieldStyle(.roundedBorder)
            .frame(width: 560)
            .onAppear { model.reload() }
            // Update…'s review (decision 1033), a sheet over the pane: what changed, then one question.
            .sheet(
                isPresented: Binding(get: { model.update != nil }, set: { if !$0 { model.cancelUpdate() } })
            ) {
                if let state = model.update { PluginUpdateSheet(model: model, state: state) }
            }
        }

        /// The removal question in the pane itself: what goes, what stays, Cancel and Remove.
        private func removalSection(_ row: PluginSummary) -> some View {
            Section {
                Text("Remove \(row.name)?").font(.headline)
                Text(CatalogsModel.removalWords(row)).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Cancel") { model.cancelRemove() }.keyboardShortcut(.cancelAction)
                    Button("Remove", role: .destructive) { model.confirmRemove() }
                }
            }
        }

        /// The question before a tightening that deletes stored data (decision 997): what it deletes, with the counts,
        /// and that clearing the tightening later does not bring it back.
        private func tighteningSection(_ question: CatalogsModel.TighteningQuestion) -> some View {
            Section {
                Text("Make the terms of \(question.name) stricter?").font(.headline)
                Text(CatalogsModel.tighteningWords(question)).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Cancel") { model.cancelTighten() }.keyboardShortcut(.cancelAction)
                    Button("Delete and Tighten", role: .destructive) { model.confirmTighten() }
                }
            }
        }

        // MARK: Install

        @ViewBuilder private var installSection: some View {
            Section("Install") {
                if let install = model.install {
                    installFlow(install)
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        TextField(
                            model.canInstallFromGit ? "Folder or https address" : "Folder", text: $address
                        )
                        .onSubmit { model.beginInstall(address) }
                        .accessibilityLabel("Plugin folder or address")
                        Button("Choose…") { chooseFolder() }
                        Button("Review") { model.beginInstall(address) }
                            .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Text("You read the plugin's terms and what it may reach before anything is installed.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }

        @ViewBuilder private func installFlow(_ install: CatalogsModel.InstallState) -> some View {
            switch install.phase {
            case .preparing:
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Reading \(install.source)…").foregroundStyle(.secondary)
                }
            case .asking(let lines, let blocked):
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if blocked {
                    Text("The manifest has errors; it cannot be installed.").foregroundStyle(colors.hard)
                }
                HStack {
                    Spacer()
                    Button("Cancel") { model.cancelInstall() }.keyboardShortcut(.cancelAction)
                    Button("Install") { model.confirmInstall() }
                        .disabled(blocked)
                        .keyboardShortcut(.defaultAction)
                        .help("Accept these terms and hosts")
                }
            case .failed(let why):
                Text(why).foregroundStyle(colors.hard).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Close") { model.cancelInstall() }
                }
            }
        }

        /// An origin without its long folder path: "folder …/example-feed".
        static func shortOrigin(_ origin: String) -> String {
            guard origin.hasPrefix("folder "), let slash = origin.lastIndex(of: "/") else { return origin }
            return "folder …" + origin[slash...]
        }

        private func chooseFolder() {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.prompt = "Choose"
            panel.message = "Choose a folder holding a plugin's plugin.json."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            address = url.path
            model.beginInstall(url.path)
        }

        // MARK: One plugin

        @ViewBuilder private func plugin(_ row: PluginSummary) -> some View {
            Section {
                LabeledContent("Plugin") {
                    Text("\(row.kindWords) · \(row.license) · \(Self.shortOrigin(row.origin))").foregroundStyle(
                        .secondary)
                }
                LabeledContent("May reach") { Text(row.hosts.joined(separator: ", ")).foregroundStyle(.secondary) }
                // Two plugins that read the same site's sent pages: neither gets them (decision 999).
                ForEach(row.sharedPageHostWords, id: \.self) { line in
                    Text(line).font(.callout).foregroundStyle(colors.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Terms")
                    Text(PluginSummaryText.terms(row.terms))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let credit = row.terms.attribution {
                    LabeledContent("Credit") { Text(credit).foregroundStyle(.secondary) }
                }
                LabeledContent("Last run") {
                    Text(
                        PluginSummaryText.lastRun(row.lastRun) {
                            $0.formatted(date: .abbreviated, time: .shortened)
                        }
                            + (row.expiredProducts > 0 ? "; \(row.expiredProducts) out of date" : "")
                    )
                    .foregroundStyle(row.expiredProducts > 0 ? colors.soft : .secondary)
                    .multilineTextAlignment(.trailing)
                }
                if !row.intact {
                    Text(
                        "Changed since you accepted it, so it will not run. Update… reads it again from its source; "
                            + "or remove it and install it again."
                    )
                    .font(.callout).foregroundStyle(colors.hard)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Group {
                    ForEach(row.settings) { setting in settingRow(row, setting) }
                    tightenings(row)
                }
                .disabled(model.removing == row.id)
                if let line = model.runResults[row.id] {
                    Text(line).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Remove…", role: .destructive) { model.askRemove(row.id) }
                        .disabled(model.isBusy(row.id) || model.removing != nil)
                        .help(
                            model.running.contains(row.id)
                                ? "Wait for the run to finish"
                                : model.removing == nil ? "Remove this plugin" : "Wait for the removal to finish")
                    Spacer()
                    if model.isBusy(row.id) { ProgressView().controlSize(.small) }
                    if model.removing == row.id { Text("Removing…").font(.callout).foregroundStyle(.secondary) }
                    Button("Update…") { model.beginUpdate(row.id) }
                        .disabled(model.isBusy(row.id) || model.update != nil)
                        .help(
                            model.running.contains(row.id)
                                ? "Wait for the run to finish"
                                : "Read it again from its source and review what changed")
                    Button("Run") { model.run(row.id) }
                        .disabled(!row.intact || model.isBusy(row.id) || !row.missingSettings.isEmpty)
                        .help(
                            row.missingSettings.isEmpty
                                ? "Fetch its feed and write its catalog"
                                : "Enter \(row.missingSettings.joined(separator: ", ")) first")
                }
            } header: {
                Text("\(row.name) \(row.version)").font(.headline)
            }
        }

        @ViewBuilder private func settingRow(_ row: PluginSummary, _ setting: PluginSummary.SettingStatus)
            -> some View
        {
            let key = "\(row.id).\(setting.key)"
            if setting.secret {
                HStack(alignment: .firstTextBaseline) {
                    SecureField(
                        setting.label + (setting.isSet ? " (saved)" : setting.required ? " (needed)" : ""),
                        text: Binding(get: { secretEntries[key] ?? "" }, set: { secretEntries[key] = $0 })
                    )
                    .onSubmit { saveSecret(row, setting) }
                    Button("Save") { saveSecret(row, setting) }
                        .disabled((secretEntries[key] ?? "").isEmpty)
                    Button("Remove") { model.removeSecret(row.id, key: setting.key) }
                        .disabled(!setting.isSet)
                }
                Text("Kept in this Mac's keychain and never shown.").font(.caption).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    TextField(
                        setting.label + (setting.required ? " (needed)" : ""),
                        text: Binding(
                            get: { entries[key] ?? setting.plainValue ?? "" }, set: { entries[key] = $0 })
                    )
                    .onSubmit { savePlain(row, setting) }
                    Button("Save") { savePlain(row, setting) }
                        .disabled(
                            PluginSettingEntry.plainToSave(typed: entries[key], saved: setting.plainValue) == nil)
                }
            }
        }

        /// Return in a field nobody typed in writes nothing, as its Save is off (decision 1977).
        private func savePlain(_ row: PluginSummary, _ setting: PluginSummary.SettingStatus) {
            let typed = entries["\(row.id).\(setting.key)"]
            guard let value = PluginSettingEntry.plainToSave(typed: typed, saved: setting.plainValue) else { return }
            model.savePlain(row.id, key: setting.key, value: value)
        }

        private func saveSecret(_ row: PluginSummary, _ setting: PluginSummary.SettingStatus) {
            let key = "\(row.id).\(setting.key)"
            let value = secretEntries[key] ?? ""
            // The field is emptied whether or not the value was kept; the model never holds it.
            secretEntries[key] = nil
            guard !value.isEmpty else { return }
            model.saveSecret(row.id, key: setting.key, value: value)
        }

        @ViewBuilder private func tightenings(_ row: PluginSummary) -> some View {
            DisclosureGroup("Make the terms stricter") {
                Toggle(
                    "Keep photos",
                    isOn: Binding(
                        get: { row.terms.mayKeepPhotos },
                        set: { if !$0 { model.tighten(row.id, .init(noPhotos: true)) } })
                )
                .disabled(!row.terms.mayKeepPhotos)
                Toggle(
                    "Show in the app",
                    isOn: Binding(
                        get: { row.terms.mayShowInApp },
                        set: { if !$0 { model.tighten(row.id, .init(noShow: true)) } })
                )
                .disabled(!row.terms.mayShowInApp)
                Toggle(
                    "Keep products",
                    isOn: Binding(
                        get: { row.terms.mayStoreProducts },
                        set: { if !$0 { model.tighten(row.id, .init(noStore: true)) } })
                )
                .disabled(!row.terms.mayStoreProducts)
                HStack(alignment: .firstTextBaseline) {
                    TextField(
                        "Refresh within days",
                        text: Binding(
                            get: { entries["\(row.id).refresh"] ?? row.terms.refreshDays.map(String.init) ?? "" },
                            set: { entries["\(row.id).refresh"] = $0 })
                    )
                    .frame(maxWidth: 220)
                    Button("Set") {
                        if let days = Int(entries["\(row.id).refresh"] ?? "") {
                            model.tighten(row.id, .init(refreshDays: days))
                        }
                    }
                    .disabled(Int(entries["\(row.id).refresh"] ?? "") == nil)
                }
                HStack {
                    Text(CatalogsModel.clearWords).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Clear My Changes") {
                        entries["\(row.id).refresh"] = nil
                        model.tighten(row.id, .init(clear: true))
                    }
                    .disabled(row.tightenings.isEmpty)
                }
            }
        }
    }

    /// Update…'s sheet (decision 1033): the new version read from the plugin's source, `PluginUpdateSummary`'s lines as
    /// `atelier plugins update` prints them, and one question, its button destructive when accepting deletes stored
    /// data or adds reach; then what happened, or why it was refused, in words.
    struct PluginUpdateSheet: View {
        @Environment(\.studioColors) private var colors
        let model: CatalogsModel
        let state: CatalogsModel.UpdateState

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline)
                content
            }
            .padding(20)
            .frame(width: 600, alignment: .leading)
            // Escape would close it while the swap runs, before it says what happened (decision 1979).
            .interactiveDismissDisabled(state.phase == .applying)
        }

        /// The button that accepts the update. Its role alone colors it only in an alert, not in a sheet, so a destructive
        /// one's words are red (decision 2088).
        struct ConfirmButton: View {
            let words: String
            let isDestructive: Bool
            let isBlocked: Bool
            let action: () -> Void
            @Environment(\.studioColors) private var colors

            var body: some View {
                Button(role: isDestructive ? .destructive : nil, action: action) {
                    if isDestructive, !isBlocked {
                        Text(words).foregroundStyle(colors.hard)
                    } else {
                        Text(words)
                    }
                }
                .disabled(isBlocked)
                .help("Accept what changed")
            }
        }

        private var title: String {
            switch state.phase {
            case .preparing, .asking: "Update \(state.name)?"
            case .applying: "Updating \(state.name)…"
            case .done: "\(state.name)"
            case .failed: "\(state.name) was not updated"
            }
        }

        @ViewBuilder private var content: some View {
            switch state.phase {
            case .preparing:
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Reading \(state.name) again from its source…").foregroundStyle(.secondary)
                }
                buttons { Button("Cancel") { model.cancelUpdate() }.keyboardShortcut(.cancelAction) }
            case .asking(let lines, let blocked, let destructive, let confirm):
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .frame(maxHeight: 420)
                if blocked {
                    Text("The new version's manifest has errors; it cannot be updated.").foregroundStyle(colors.hard)
                }
                buttons {
                    Button("Cancel") { model.cancelUpdate() }.keyboardShortcut(.cancelAction)
                    ConfirmButton(words: confirm, isDestructive: destructive, isBlocked: blocked) {
                        model.confirmUpdate()
                    }
                }
            case .applying:
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Swapping in the new copy…").foregroundStyle(.secondary)
                }
            case .done(let lines):
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line).fixedSize(horizontal: false, vertical: true)
                    }
                }
                buttons { Button("Done") { model.cancelUpdate() }.keyboardShortcut(.defaultAction) }
            case .failed(let why):
                Text(why).foregroundStyle(colors.hard).fixedSize(horizontal: false, vertical: true)
                buttons { Button("Close") { model.cancelUpdate() }.keyboardShortcut(.defaultAction) }
            }
        }

        private func buttons<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
            HStack {
                Spacer()
                content()
            }
        }
    }

    /// The Catalogs pane as a sheet over the window, for `--catalogs-pane` (decision 954): a screenshot writes the
    /// studio's window alone, never the Settings window.
    struct CatalogsSheet: View {
        let model: StudioModel
        let catalogs: CatalogsModel

        var body: some View {
            VStack(spacing: 0) {
                CatalogsView(model: catalogs)
                HStack {
                    Spacer()
                    Button("Done") {
                        catalogs.cancelInstall()
                        model.showsCatalogs = false
                    }
                }
                .padding([.horizontal, .bottom], 16)
            }
        }
    }
#endif
