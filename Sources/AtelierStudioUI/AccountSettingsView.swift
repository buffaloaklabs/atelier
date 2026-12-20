#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// Settings' Accounts pane (decision 1181): the Claude account the `claude` CLI is signed in to, which every Claude
    /// call the app makes bills to, read from `claude auth status --json` through `reader`, with Refresh. The app never
    /// signs in; with no account it says how to in Terminal.
    struct AccountSettingsView: View {
        @Environment(\.studioColors) private var colors
        let reader: (any ClaudeAccountReading)?
        /// The clock the expiry is read against; a screenshot passes a fixed one.
        var now: @Sendable () -> Date = { Date() }
        @State private var status: ClaudeAccountStatus?
        @State private var reading = false

        var body: some View {
            Form {
                Section("Claude") {
                    content
                    HStack {
                        Text("Read from `claude auth status`. The app never signs in or out.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if reading { ProgressView().controlSize(.small) }
                        Button("Refresh") { Task { await refresh() } }
                            .disabled(reader == nil || reading)
                    }
                }
            }
            .formStyle(.grouped)
            .frame(width: 460)
            .task { await refresh() }
        }

        @ViewBuilder private var content: some View {
            if reader == nil {
                Text("No Claude account reader is linked into this build.").foregroundStyle(.secondary)
            } else if case .signedIn(let account) = status {
                LabeledContent("Signed in as") {
                    Text(account.email ?? "an account with no email").textSelection(.enabled)
                }
                if let organization = account.orgName {
                    LabeledContent("Organization") { Text(organization) }
                }
                if let plan = ClaudeAccountText.plan(account) {
                    LabeledContent("Plan") { Text(plan) }
                }
                Text(ClaudeAccountText.billing(account)).fixedSize(horizontal: false, vertical: true)
                if let expiry = ClaudeAccountText.expiry(account, now: now()) {
                    Text(expiry).font(.callout).foregroundStyle(.secondary)
                }
            } else if let status, let line = ClaudeAccountText.unavailable(status) {
                Text(line).foregroundStyle(colors.hard).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Reading the claude CLI's sign-in…").foregroundStyle(.secondary)
            }
        }

        private func refresh() async {
            guard let reader, !reading else { return }
            reading = true
            status = await reader.read()
            reading = false
        }
    }

    /// Settings' Accounts pane as a sheet over the window, for `--account-settings` (decision 1181): a screenshot writes
    /// the studio's window alone, and a screenshot launch's reader is the made-up account's.
    struct AccountSettingsSheet: View {
        let model: StudioModel

        private var reader: (any ClaudeAccountReading)? { StudioLaunch.services.claudeAccount }

        /// The made-up account's expiry is read against a fixed day a month before it, so the shot always reads
        /// "expires"; a real account's against the clock.
        private var now: @Sendable () -> Date {
            if reader is StandInClaudeAccountReader {
                return { Date(timeIntervalSince1970: 1_797_789_600) }
            }
            return { Date() }
        }

        var body: some View {
            VStack(spacing: 0) {
                AccountSettingsView(reader: reader, now: now)
                HStack {
                    Spacer()
                    Button("Done") { model.showsAccountSettings = false }
                }
                .padding([.horizontal, .bottom], 16)
            }
        }
    }
#endif
