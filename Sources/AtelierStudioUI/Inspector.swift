#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The right-hand panel: the score and its change, the invalid banner whenever the report is not valid, the
    /// findings sorted by change, and the selected item.
    struct Inspector: View {
        @Bindable var model: StudioModel

        var body: some View {
            if let session = model.session {
                let report = session.report
                VStack(alignment: .leading, spacing: 0) {
                    scoreHeader(report: report, session: session)
                    if let banner = InspectorText.invalidBanner(report) {
                        InvalidBanner(text: banner)
                    }
                    if let notice = model.notice {
                        NoticeView(notice: notice, model: model)
                    }
                    Divider()
                    findings(report)
                    if let id = model.selectedItemID, let item = session.layout.item(id) {
                        Divider()
                        SelectedItemView(item: item)
                    }
                }
            } else {
                ContentUnavailableView("No Layout", systemImage: "square.dashed")
            }
        }

        private func scoreHeader(report: RuleReport, session: EditSession) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text("SCORE")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline) {
                    Text(InspectorText.score(model.lastDelta, current: report))
                        .font(.system(size: 22, weight: .semibold).monospacedDigit())
                        .foregroundStyle(scoreColor)
                    Spacer()
                    if let profile = session.profile {
                        Text(profile.id)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Judged under the profile \(profile.id)")
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }

        private var scoreColor: Color {
            guard let delta = model.lastDelta else { return .primary }
            if delta.scoreAfter < delta.scoreBefore - ReportDelta.scoreTolerance { return .orange }
            if delta.scoreAfter > delta.scoreBefore + ReportDelta.scoreTolerance { return .green }
            return .primary
        }

        private func findings(_ report: RuleReport) -> some View {
            let rows =
                model.lastDelta.map(InspectorText.findings) ?? InspectorText.findingsWithoutDelta(report)
            return VStack(alignment: .leading, spacing: 0) {
                Text(model.lastDelta == nil ? "FINDINGS" : "FINDINGS, CHANGED FIRST")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                List(rows.indices, id: \.self) { index in
                    FindingRow(change: rows[index])
                        .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    /// "Invalid: passageConnectivity 1′ 8″ (needs 2′ 6″)": shown whenever the report has a hard failure.
    struct InvalidBanner: View {
        let text: String

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "xmark.octagon.fill")
                Text(text)
                    .font(.callout.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    /// The model's notice: a refusal, a store error, or a change on disk with the offer to read the layout again.
    private struct NoticeView: View {
        let notice: StudioModel.Notice
        let model: StudioModel

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(notice.message)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                    if notice.offersReload {
                        Button("Open Again") { model.reloadActiveVariant() }
                            .controlSize(.small)
                    }
                }
                Spacer(minLength: 0)
                Button {
                    model.notice = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Dismiss")
            }
            .padding(8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    /// The selected item: its ID, kind, size and position in feet and inches, yaw and lock.
    struct SelectedItemView: View {
        let item: PlacedItem

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text("SELECTED")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack {
                    Text(item.id).font(.headline)
                    Spacer()
                    Image(systemName: item.locked ? "lock.fill" : "lock.open")
                        .foregroundStyle(.secondary)
                        .help(item.locked ? "Locked" : "Unlocked")
                }
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                    row("Kind", InspectorText.kind(item.kind))
                    row("Size", InspectorText.size(item.size))
                    row("Position", InspectorText.position(item.position))
                    row("Yaw", InspectorText.yaw(item.yawDegrees))
                }
                .font(.callout)
            }
            .padding(12)
        }

        private func row(_ label: String, _ value: String) -> some View {
            GridRow {
                Text(label).foregroundStyle(.secondary)
                Text(value).monospacedDigit()
            }
        }
    }
#endif
