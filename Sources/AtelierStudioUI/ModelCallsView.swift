#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// The model calls, as the Designer and Critique sheets and Designer > Model Calls… show them: this launch's count
    /// against its cap, the ledger's counts by billing, and the models with their billing and concurrency, as `atelier
    /// models list` prints them (decision 376).
    struct ModelCallsView: View {
        let tally: Result<CallTally, CallTallyError>?
        let models: [ModelChoice]

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text("MODEL CALLS")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(ModelCallsView.lines(tally: tally), id: \.self) { line in
                    Text(line).font(.callout)
                }
                ForEach(models) { model in
                    Text(ModelCallsView.line(model))
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }

        /// The session's line and the ledger's, or the ledger's error in its own words.
        static func lines(tally: Result<CallTally, CallTallyError>?) -> [String] {
            switch tally {
            case nil:
                return ["Reading the ledger…"]
            case .failure(let error):
                return [error.description]
            case .success(let tally):
                return [
                    "This session: \(tally.sinceLaunch) of \(tally.launchCap) calls",
                    "The ledger holds \(tally.subscription) subscription, \(tally.privateCloudCompute) Private Cloud "
                        + "Compute and \(tally.api) API calls",
                ]
            }
        }

        /// `claude-code:claude-opus-5-5  subscription  concurrency 3`, as `atelier models list` prints it.
        static func line(_ model: ModelChoice) -> String {
            "\(model.name)  \(model.billing)  concurrency \(model.concurrency)"
        }
    }

    /// Designer > Model Calls…: the calls on their own, with the tally read again when it opens.
    struct ModelCallsSheet: View {
        let model: StudioModel

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                Text("Model Calls").font(.headline)
                ModelCallsView(tally: model.callTally, models: model.modelChoices)
                HStack {
                    Spacer()
                    Button("Done") { model.showsModelCalls = false }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 460)
            .task { await model.refreshTally() }
        }
    }

    /// A model in a popup: "name · billing".
    func modelLabel(_ model: ModelChoice) -> String {
        "\(model.name) · \(model.billing)"
    }
#endif
