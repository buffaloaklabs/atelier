import AtelierCore
import Foundation

/// What the owner reads before accepting an update (decision 990): what changed, old beside new, then why they are
/// asked, in the words `atelier plugins update` prints.
public enum PluginUpdateSummary {
    public static func lines(_ plan: PluginUpdatePlan) -> [String] {
        let changes = plan.changes
        let manifest = plan.manifest
        var lines = [
            "\(manifest.name) \(changes.oldVersion.map { "\($0) -> " } ?? "")\(manifest.version) "
                + "(id \(manifest.id), tier \(manifest.tier))",
            "  from: \(plan.origin.words)",
        ]
        if plan.origin != plan.record.origin { lines.append("  installed from: \(plan.record.origin.words)") }
        if !plan.intact {
            lines.append("  the installed copy changed since you accepted it; this update replaces it")
        }
        guard !plan.isUnchanged else {
            lines.append("  files hash: \(plan.treeHash), the one you accepted")
            // Finishing an interrupted update, or a tightening made before decision 992, can still delete data.
            if let loss = plan.dataLoss.words {
                lines.append("  the terms in force are not yet applied to its data: \(loss)")
                lines.append("Asking because \(PluginUpdateReason.deletesData.words).")
            }
            return lines
        }
        if let fields = changes.changedFields {
            if !fields.isEmpty {
                let shown = fields.prefix(20).map { $0.isEmpty ? "/" : $0 }
                lines.append(
                    "  manifest fields changed: \(shown.joined(separator: ", "))"
                        + (fields.count > 20 ? " and \(fields.count - 20) more" : ""))
            } else {
                lines.append("  manifest: unchanged")
            }
        } else {
            lines.append("  manifest: the installed one does not read, so every field is shown as new")
        }
        if changes.hostsAdded.isEmpty && changes.hostsRemoved.isEmpty {
            lines.append("  hosts it may reach: \(manifest.network.hosts.joined(separator: ", ")) (unchanged)")
        } else {
            lines.append("  hosts it may reach: \(manifest.network.hosts.joined(separator: ", "))")
            if !changes.hostsAdded.isEmpty {
                lines.append("  hosts added: \(changes.hostsAdded.joined(separator: ", "))")
            }
            if !changes.hostsRemoved.isEmpty {
                lines.append("  hosts removed: \(changes.hostsRemoved.joined(separator: ", "))")
            }
        }
        if let old = changes.oldTerms, old == changes.newTerms {
            lines.append("  terms: \(PluginSummaryText.terms(changes.newTerms)) (unchanged)")
        } else {
            lines.append(
                "  terms were: "
                    + (changes.oldTerms.map(PluginSummaryText.terms)
                        ?? "unknown; terms version \(changes.oldTermsVersion)"))
            lines.append("  terms now: \(PluginSummaryText.terms(changes.newTerms))")
        }
        if let credit = manifest.terms.attribution { lines.append("  attribution: \(credit)") }
        if changes.oldTier != changes.newTier { lines.append("  tier: \(changes.oldTier) -> \(changes.newTier)") }
        if changes.programChanged {
            if let old = changes.oldProgram {
                lines.append(
                    "  program was: "
                        + (old.interpreter.map { "a script, run by \($0)" } ?? "a compiled program")
                        + " (\(old.executable))")
            }
            if let program = manifest.program {
                lines += PluginInstallSummary.programLines(program)
            } else {
                lines.append("  program: none (a feed Drawing Room fetches)")
            }
        }
        for setting in changes.settingsAdded {
            lines.append(
                "  setting added: \(setting.key)" + (setting.secret ? ", a secret" : "")
                    + (setting.required ? ", required" : ""))
        }
        for key in changes.settingsRemoved {
            lines.append("  setting removed: \(key); its saved value is deleted")
        }
        for key in changes.settingsTurnedSecret {
            lines.append("  setting \(key) is now a secret; its saved value is deleted, so set it again")
        }
        for key in changes.settingsTurnedPlain {
            lines.append("  setting \(key) is no longer a secret; its saved secret is deleted, so set it again")
        }
        if !plan.record.tightenings.isEmpty {
            lines.append(
                "  your tightenings are kept: the terms in effect are "
                    + PluginSummaryText.terms(plan.record.tightenings.effectiveTerms(of: manifest.terms)))
        }
        lines.append("  files hash: \(changes.oldHash) -> \(changes.newHash)")
        for finding in plan.findings { lines.append("  \(finding)") }
        if let loss = plan.dataLoss.words { lines.append("  \(loss)") }
        if !plan.reasons.isEmpty {
            lines.append("Asking because \(plan.reasons.map(\.words).joined(separator: ", ")).")
        }
        lines.append(PluginInstallSummary.enforcementNote)
        return lines
    }

    /// What an accepted update did, after "Updated <id>.".
    public static func outcomeLines(_ outcome: PluginUpdateOutcome) -> [String] {
        var lines: [String] = []
        if !outcome.settingsDropped.isEmpty {
            lines.append("Settings the new version dropped: \(outcome.settingsDropped.joined(separator: ", ")).")
        }
        if !outcome.secretsDeleted.isEmpty {
            lines.append("Secrets deleted from the keychain: \(outcome.secretsDeleted.joined(separator: ", ")).")
        }
        let stored = outcome.stored
        if stored.headersRewritten > 0 {
            lines.append(
                "The stricter terms now apply to its fetched data (\(stored.headersRewritten) catalog "
                    + "\(stored.headersRewritten == 1 ? "file" : "files")).")
        }
        if let removed = stored.removed {
            lines.append(
                "Its terms no longer let products be kept: \(removed.productsDropped) products and "
                    + "\(removed.filesDeleted) catalog files were deleted.")
        }
        if stored.photosDeleted > 0 {
            lines.append("Its terms no longer let photos be kept: \(stored.photosDeleted) photos were deleted.")
        }
        if stored.expiryMoved > 0 {
            lines.append("\(stored.expiryMoved) listings now expire sooner, under its shorter refresh limit.")
        }
        if let purged = stored.purged, !purged.isEmpty {
            lines.append("\(purged.sourceEntriesDropped) expired listings past its removal deadline were dropped.")
        }
        lines += outcome.problems
        return lines
    }
}
