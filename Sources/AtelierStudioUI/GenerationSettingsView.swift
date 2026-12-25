#if os(macOS)
    import AtelierCore
    import AppKit
    import AtelierStudio
    import SwiftUI

    /// The cap's field as typed (decision 451), saved to `ATELIER_DATA_DIR/generation.json` only when it reads.
    struct GenerationSettingsDraft: Equatable {
        var cap: String

        init(_ settings: GenerationSettings) {
            cap = "\(settings.monthlyCapUSD)"
        }

        /// The settings this field makes, or the first problem with it, a sentence.
        func settings() -> Result<GenerationSettings, GenerationSettingsError> {
            let text = cap.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "$", with: "")
            guard let amount = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else {
                return .failure(.invalid("The monthly cap must be a number of dollars."))
            }
            let settings = GenerationSettings(monthlyCapUSD: amount)
            if let problem = settings.problems.first { return .failure(.invalid(problem)) }
            return .success(settings)
        }

        /// Writes the settings to `dataDirectory`, or says why not.
        func save(to dataDirectory: URL) -> String? {
            switch settings() {
            case .failure(let error): return error.description
            case .success(let settings):
                do throws(GenerationSettingsError) {
                    try settings.write(to: dataDirectory)
                    return nil
                } catch {
                    return error.description
                }
            }
        }
    }

    /// A service's key in Settings (decisions 447 and 451): whether one is saved, a secure field to enter or replace it,
    /// and Remove. The key is written to the store and the field emptied; it is never read back or shown.
    struct SecretKeyDraft: Equatable {
        let account: SecretAccount
        var entry = ""
        private(set) var isSaved: Bool
        private(set) var problem: String?

        init(account: SecretAccount, store: any SecretStore) {
            self.account = account
            isSaved = store.hasSecret(for: account)
        }

        static func == (lhs: SecretKeyDraft, rhs: SecretKeyDraft) -> Bool {
            lhs.account == rhs.account && lhs.entry == rhs.entry && lhs.isSaved == rhs.isSaved
                && lhs.problem == rhs.problem
        }

        /// What the row says about the key, never the key.
        var status: String {
            isSaved ? "A key is saved in this Mac's Keychain." : "No key is saved."
        }

        var canSave: Bool { !entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        mutating func save(to store: any SecretStore) {
            do throws(SecretError) {
                try store.save(entry, for: account)
                problem = nil
            } catch {
                problem = error.description
            }
            entry = ""
            isSaved = store.hasSecret(for: account)
        }

        mutating func remove(from store: any SecretStore) {
            do throws(SecretError) {
                try store.remove(for: account)
                problem = nil
            } catch {
                problem = error.description
            }
            isSaved = store.hasSecret(for: account)
        }
    }

    /// Settings > Generation: the month's cap and this month's spend, the Tripo key in the Keychain, and the models chosen
    /// for the style judge, the photo instructions and the designer conversation.
    struct GenerationSettingsView: View {
        let dataDirectory: URL
        var spending: (any GenerationSpending)?
        let secrets: any SecretStore
        @Environment(\.studioColors) private var colors
        @State private var draft = GenerationSettingsDraft(GenerationSettings())
        @State private var tripo: SecretKeyDraft
        @State private var problem: String?
        @State private var saved = false
        @State private var spent: Money?
        /// The house project's window-board folder on this Mac, kept in the app's defaults and never in git (decision
        /// 897).
        let boardLocation: HouseBoardLocation
        @State private var boardFolder: URL?
        @State private var boardProblem: String?

        /// The models the style judge offers, and where the owner's choice is kept (decision 1069).
        let styleJudgeModels: [String]
        let styleJudgeSetting: PieceStyleJudgeSetting
        @State private var styleJudgeModel = ""

        /// The models that can read photo instructions, and where the owner's choice is kept (decision 1335); with no
        /// such model the section is left out. Without a setting given it is `none`, so no pane reads or writes the
        /// owner's choice by omission (decision 1336).
        let instructionModels: [String]
        let instructionSetting: PhotoInstructionSetting
        /// The model used, `PhotoInstructionSetting.offValue`, or empty for a stored model no longer offered.
        @State private var instructionModel = ""
        /// The models the designer conversation offers, and where the owner's choice is kept (decisions 1212 and 1214).
        let editParserModels: [String]
        let editParserSetting: EditParserSetting
        @State private var editParserModel = ""

        init(
            dataDirectory: URL, spending: (any GenerationSpending)?, secrets: any SecretStore,
            boardLocation: HouseBoardLocation = HouseBoardLocation(defaults: .standard),
            styleJudgeModels: [String] = [],
            styleJudgeSetting: PieceStyleJudgeSetting = PieceStyleJudgeSetting(defaults: .standard),
            instructionModels: [String] = [],
            instructionSetting: PhotoInstructionSetting = .none,
            editParserModels: [String] = [],
            editParserSetting: EditParserSetting = EditParserSetting(defaults: .standard)
        ) {
            self.instructionModels = instructionModels
            self.instructionSetting = instructionSetting
            _instructionModel = State(
                initialValue: Self.shownInstructionModel(instructionSetting, among: instructionModels))
            self.editParserModels = editParserModels
            self.editParserSetting = editParserSetting
            _editParserModel = State(initialValue: editParserSetting.chosenModel(among: editParserModels) ?? "")
            self.styleJudgeModels = styleJudgeModels
            self.styleJudgeSetting = styleJudgeSetting
            _styleJudgeModel = State(initialValue: styleJudgeSetting.chosenModel(among: styleJudgeModels) ?? "")
            self.boardLocation = boardLocation
            _boardFolder = State(initialValue: boardLocation.chosenURL)
            self.dataDirectory = dataDirectory
            self.spending = spending
            self.secrets = secrets
            _tripo = State(initialValue: SecretKeyDraft(account: .tripo, store: secrets))
        }

        var body: some View {
            Form {
                Section("Generation") {
                    TextField("Monthly cap (US dollars)", text: $draft.cap)
                    if let spent { Text("This month: \(spent.words)").font(.callout) }
                    if let problem {
                        Text(problem).font(.callout).foregroundStyle(colors.hard).fixedSize(
                            horizontal: false, vertical: true)
                    }
                    HStack {
                        Spacer()
                        if saved { Text("Saved").font(.caption).foregroundStyle(.secondary) }
                        Button("Save Cap") {
                            problem = draft.save(to: dataDirectory)
                            saved = problem == nil
                        }
                    }
                }
                Section("Tripo API key") {
                    LabeledContent("Key") {
                        Text(tripo.status).foregroundStyle(.secondary)
                    }
                    SecureField(tripo.isSaved ? "Replace key" : "Enter key", text: $tripo.entry)
                        .onSubmit { if tripo.canSave { tripo.save(to: secrets) } }
                    if let keyProblem = tripo.problem {
                        Text(keyProblem).font(.callout).foregroundStyle(colors.hard)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Text("Kept in the Keychain and never shown.").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Remove", role: .destructive) { tripo.remove(from: secrets) }
                            .disabled(!tripo.isSaved)
                        Button("Save Key") { tripo.save(to: secrets) }
                            .disabled(!tripo.canSave)
                            .keyboardShortcut(.defaultAction)
                    }
                }
                if !instructionModels.isEmpty { instructionSection }
                Section("Style judge") {
                    Picker("Model", selection: $styleJudgeModel) {
                        Text("None chosen").tag("")
                        ForEach(styleJudgeModels, id: \.self) {
                            Text(ModelNameText.readable($0, among: styleJudgeModels)).tag($0)
                        }
                    }
                    .onChange(of: styleJudgeModel) {
                        // None clears a stored choice only when this picker offers it, so a model shown as unusable
                        // stays named until another is chosen (decision 1073).
                        if styleJudgeModel.isEmpty {
                            if styleJudgeSetting.unusableChoice(among: styleJudgeModels) == nil {
                                styleJudgeSetting.clear()
                            }
                        } else {
                            styleJudgeSetting.choose(styleJudgeModel)
                        }
                    }
                    // A model chosen in the piece sheet shows here at once (decision 1076).
                    .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
                        let chosen = styleJudgeSetting.chosenModel(among: styleJudgeModels) ?? ""
                        if chosen != styleJudgeModel { styleJudgeModel = chosen }
                    }
                    if let unusable = styleJudgeSetting.unusableChoice(among: styleJudgeModels) {
                        Text(unusable).font(.callout).foregroundStyle(colors.hard)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(
                        "Judges a piece's style from its photo or model when it is added, once a model is chosen here "
                            + "or in the piece sheet. Only models that can read images are offered. Each judgment is "
                            + "one call, counted in the ledger."
                    )
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Section("Designer conversation") {
                    Picker("Model", selection: $editParserModel) {
                        Text("None chosen").tag("")
                        ForEach(editParserModels, id: \.self) {
                            Text(ModelNameText.readable($0, among: editParserModels)).tag($0)
                        }
                    }
                    .onChange(of: editParserModel) {
                        if editParserModel.isEmpty {
                            // A stored name no longer offered reads as none here; it is cleared only by a choice.
                            if editParserSetting.unusableChoice(among: editParserModels) == nil {
                                editParserSetting.clear()
                            }
                        } else {
                            editParserSetting.choose(editParserModel)
                        }
                    }
                    if let unusable = editParserSetting.unusableChoice(among: editParserModels) {
                        Text(unusable).font(.callout).foregroundStyle(colors.hard)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(
                        "Reads a request to the designer when the on-device model cannot. Each request it reads is one "
                            + "call on your subscription, counted in the ledger."
                    )
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Section("House project") {
                    LabeledContent("Window board folder") {
                        Text(boardFolder?.path ?? "None chosen")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if let boardProblem {
                        Text(boardProblem).font(.callout).foregroundStyle(colors.hard)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Text("Read only, to propose window coverings. Kept on this Mac.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear", role: .destructive) {
                            boardLocation.clear()
                            boardFolder = nil
                            boardProblem = nil
                        }
                        .disabled(!boardLocation.hasChoice)
                        Button("Choose…") { chooseBoardFolder() }
                    }
                }
            }
            .formStyle(.grouped)
            // A grouped form draws its fields with no box, so they do not look like fields.
            .textFieldStyle(.roundedBorder)
            .frame(width: 460)
            .task {
                do throws(GenerationSettingsError) {
                    draft = GenerationSettingsDraft(try GenerationSettings.read(dataDirectory: dataDirectory))
                } catch {
                    problem = error.description
                }
                spent = try? await spending?.monthToDate()
            }
            .onChange(of: draft) { saved = false }
        }

        /// The picker's value for `setting`: Off, the model used, or empty when the stored one is no longer offered.
        static func shownInstructionModel(_ setting: PhotoInstructionSetting, among models: [String]) -> String {
            setting.isOff ? PhotoInstructionSetting.offValue : setting.chosenModel(among: models) ?? ""
        }

        /// The model that reads a generation's photo instructions (decision 1335).
        private var instructionSection: some View {
            Section("Photo instructions") {
                Picker("Read photo instructions with:", selection: $instructionModel) {
                    if instructionModel.isEmpty { Text("None chosen").tag("") }
                    ForEach(instructionModels, id: \.self) {
                        Text(ModelNameText.readable($0, among: instructionModels)).tag($0)
                    }
                    Text("Off").tag(PhotoInstructionSetting.offValue)
                }
                .onChange(of: instructionModel) {
                    // Only a choice is stored: the model shown because none was chosen is not.
                    guard
                        instructionModel != Self.shownInstructionModel(instructionSetting, among: instructionModels)
                    else { return }
                    if instructionModel == PhotoInstructionSetting.offValue {
                        instructionSetting.turnOff()
                    } else if !instructionModel.isEmpty {
                        instructionSetting.choose(instructionModel)
                    }
                }
                if let unusable = instructionSetting.unusableChoice(among: instructionModels) {
                    Text(unusable).font(.callout).foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(
                    "Suggests instructions for a photo that shows more than the product, and reads yours to choose the "
                        + "parts to keep. Each reading is one call, counted in the ledger."
                )
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }

        private func chooseBoardFolder() {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.prompt = "Choose"
            panel.message = "Choose the house project's window-board folder."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try boardLocation.choose(url)
                boardFolder = url
                boardProblem = nil
            } catch {
                boardProblem = "The folder could not be remembered: \(error.localizedDescription)"
            }
        }
    }

    /// Settings' Generation pane as a sheet over the window, for `--generation-settings` (decision 451): a screenshot
    /// writes the studio's window alone, never the Settings window.
    struct GenerationSettingsSheet: View {
        let model: StudioModel

        var body: some View {
            VStack(spacing: 0) {
                GenerationSettingsView(
                    dataDirectory: DataDirectory.url(), spending: model.listingServices?.spending,
                    secrets: StudioLaunch.secrets,
                    // A screenshot never shows the owner's chosen folder: a throwaway suite holds none.
                    boardLocation: HouseBoardLocation(
                        defaults: UserDefaults(suiteName: "atelier-settings-shot-\(UUID().uuidString)") ?? .standard),
                    styleJudgeSetting: .none, instructionSetting: .none,
                    // Only a script's made-up model, since no other screenshot launch has a parser.
                    editParserModels: model.editParser?.choices ?? [], editParserSetting: .none)
                HStack {
                    Spacer()
                    Button("Done") { model.showsGenerationSettings = false }
                }
                .padding([.horizontal, .bottom], 16)
            }
        }
    }
#endif
