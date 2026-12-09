#if os(macOS)
    import AtelierCore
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

    /// Settings > Generation: the month's cap and this month's spend, and the Tripo key in the Keychain.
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

        init(dataDirectory: URL, spending: (any GenerationSpending)?, secrets: any SecretStore) {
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
            }
            .formStyle(.grouped)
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
    }

    /// Settings' Generation pane as a sheet over the window, for `--generation-settings` (decision 451): a screenshot
    /// writes the studio's window alone, never the Settings window.
    struct GenerationSettingsSheet: View {
        let model: StudioModel

        var body: some View {
            VStack(spacing: 0) {
                GenerationSettingsView(
                    dataDirectory: DataDirectory.url(), spending: model.listingServices?.spending,
                    secrets: StudioLaunch.secrets)
                HStack {
                    Spacer()
                    Button("Done") { model.showsGenerationSettings = false }
                }
                .padding([.horizontal, .bottom], 16)
            }
        }
    }
#endif
