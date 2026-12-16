import AtelierCore
import Foundation

/// What the owner reads before accepting a plugin (decisions 915 and 950): the same lines `atelier plugins install`
/// prints and the Catalogs pane shows over its Install button.
public enum PluginInstallSummary {
    /// The plugin's name, license, origin, hosts, terms, attribution, settings, files hash and findings, then the line
    /// that says the host enforces the terms but does not verify them.
    public static func lines(_ plan: PluginInstallPlan) -> [String] {
        let manifest = plan.manifest
        let terms = SuggestionSourceTerms(manifest.terms.catalogTerms, termsVersion: manifest.terms.termsVersion)
        var lines = [
            "\(manifest.name) \(manifest.version) (id \(manifest.id), tier \(manifest.tier))",
            "  license: \(manifest.license)",
            "  from: \(plan.origin.words)",
            "  hosts it may reach: \(manifest.network.hosts.joined(separator: ", "))",
            "  terms: \(PluginSummaryText.terms(terms))",
        ]
        if let credit = manifest.terms.attribution { lines.append("  attribution: \(credit)") }
        let secrets = manifest.settings.filter(\.secret).map(\.key)
        if !manifest.settings.isEmpty {
            lines.append("  settings: \(manifest.settings.map(\.key).joined(separator: ", "))")
            if !secrets.isEmpty {
                lines.append("  secrets, kept in this Mac's keychain: \(secrets.joined(separator: ", "))")
            }
        }
        lines.append("  files hash: \(plan.treeHash)")
        for finding in plan.findings { lines.append("  \(finding)") }
        lines.append(enforcementNote)
        return lines
    }

    /// Said under every install summary.
    public static let enforcementNote = "Drawing Room enforces these terms but does not verify them."
}
