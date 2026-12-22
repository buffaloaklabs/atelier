#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Ignoring a finding in the active layout and restoring it (decision 1413). Each is one undoable step.
    extension StudioModel {
        /// The finding whose Ignore… popover is up, with the note its ignore holds already when it came back worse.
        struct IgnoreRequest: Equatable {
            var finding: RuleFinding
            var identity: FindingIdentity
            var note: String
        }

        /// Whether a finding may be ignored or restored: as for the layout's style, and with no drag still landing.
        var canIgnoreFindings: Bool {
            canChangeStyle && dragPreview == nil && !editsAreOff
        }

        /// The active layout's ignored findings, from the session's layout and report, so a drag does not move them.
        var ignoredRows: [IgnoredFindingRow] {
            guard let session else { return [] }
            return IgnoredFindingRows.rows(layout: session.layout, report: session.report)
        }

        /// The first finding in the session's report that `matches`, and its identity there; `nil` with none.
        private func firstFinding(
            where matches: (RuleFinding) -> Bool
        ) -> (finding: RuleFinding, identity: FindingIdentity)? {
            guard let report = session?.report, let index = report.findings.firstIndex(where: matches),
                let identity = report.findingIdentities[index]
            else { return nil }
            return (report.findings[index], identity)
        }

        /// Opens the Ignore… popover on the finding `identity` names. A finding ignored before keeps its note in the
        /// field.
        func requestIgnore(_ identity: FindingIdentity?) {
            guard canIgnoreFindings else { return }
            guard let identity, let finding = session?.report.finding(identity) else {
                notice = Self.findingGoneNotice
                return
            }
            let note = session?.layout.ignoredFindings?.first { $0.identity == identity }?.note
            ignoreRequest = IgnoreRequest(finding: finding, identity: identity, note: note ?? "")
        }

        /// Ignores the finding `identity` names with `note` as one undoable step, at the value it has when the commit
        /// runs, dated `date`. Nothing is written when the finding is gone by then, and the notice says so.
        func ignoreFinding(_ identity: FindingIdentity, note: String, at date: Date = Date()) async {
            guard canIgnoreFindings, let target = activeTarget else { return }
            let outcome = await apply(computing: { session in
                session.ignoreOperation(for: identity, note: note, at: date)
            })
            // No outcome also comes of a save that failed, whose own notice stands: the finding is still there then.
            guard outcome == nil, activeTarget == target, let session,
                session.ignoreOperation(for: identity, note: note, at: date) == nil
            else { return }
            notice = Self.findingGoneNotice
        }

        /// Stops ignoring the finding `identity` names, as one undoable step; nothing when the layout does not ignore it.
        func restoreFinding(_ identity: FindingIdentity) async {
            guard canIgnoreFindings else { return }
            await apply(computing: { session in
                session.layout.ignoredFindings?.contains { $0.identity == identity } == true
                    ? .restoreFinding(identity) : nil
            })
        }

        /// `--ignore-finding`'s findings, each the first of its rule that can be ignored, ignored in turn and dated
        /// `date`. A rule with none is said on standard error.
        func ignoreAtLaunch(_ findings: [IgnoreFindingLaunch], at date: Date) async {
            for launch in findings {
                guard
                    let identity = firstFinding(where: {
                        $0.ruleID.rawValue == launch.ruleID && IgnoredFindingText.canIgnore($0)
                    })?.identity
                else {
                    Self.noFindingAtLaunch("--ignore-finding", rule: launch.ruleID)
                    continue
                }
                await ignoreFinding(identity, note: launch.note, at: date)
            }
        }

        /// Opens the popover `--ignore-popover` asks for, on the rule's first failing finding.
        func requestIgnoreAtLaunch(ofRule rule: String) {
            let failing = firstFinding {
                $0.ruleID.rawValue == rule && $0.status == .fail && IgnoredFindingText.canIgnore($0)
            }
            guard let failing else { return Self.noFindingAtLaunch("--ignore-popover", rule: rule) }
            requestIgnore(failing.identity)
        }

        private static func noFindingAtLaunch(_ flag: String, rule: String) {
            FileHandle.standardError.write(Data("\(flag): the layout has no such finding of '\(rule)'.\n".utf8))
        }

        /// The selected items that are a subject of, or accepted in, a finding ignored in force; empty during a drag. The
        /// canvas tags them "ignored" (decision 1414).
        var ignoredTagItemIDs: [String] {
            guard let session, mode == .edit, !isDragging, dragPreview == nil, !selection.itemIDs.isEmpty else {
                return []
            }
            let ignored = Set(
                ignoredRows.filter { $0.state == .ignored }
                    .flatMap { $0.ignore.identity.itemIDs + $0.ignore.acceptedItemIDs })
            let selected = Set(selection.itemIDs)
            return session.layout.items.map(\.id).filter { selected.contains($0) && ignored.contains($0) }
        }

        static let findingGoneNotice = Notice(message: "That finding no longer applies.")
    }
#endif
