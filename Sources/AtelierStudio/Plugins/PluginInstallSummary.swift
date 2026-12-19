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
        if let program = manifest.program { lines += programLines(program) }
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

    /// What a tier-2 plugin's program is, where it runs and what it may read and use (decisions 960, 970 and 976).
    public static func programLines(_ program: PluginProgram) -> [String] {
        [
            "  program: "
                + (program.interpreter.map { "a script, run by \($0)" } ?? "a compiled program, which must be signed")
                + " (\(program.executable))",
            "  it runs in a sandbox on this Mac: it writes only a scratch folder, has no network, and Drawing Room "
                + "fetches for it from the hosts above",
        ] + (program.feeds.isEmpty ? [] : ["  its feed addresses: " + program.feeds.joined(separator: ", ")])
            + programReach(program) + [
                "  its limits: \(PluginCeilings.programCPUSeconds) s of CPU, "
                    + "\(PluginCeilings.programMemoryBytes / (1024 * 1024)) MiB of memory, "
                    + "\(Int(program.maxRunSeconds.map(Double.init) ?? PluginCeilings.maxRunSeconds)) s in all"
            ]
    }

    /// What a program may also read and run beyond its own folder, and where a linked interpreter really is.
    public static func programReach(_ program: PluginProgram) -> [String] {
        let real = program.interpreter.map { ProgramFiles.realPath(of: URL(fileURLWithPath: $0)).path }
        let prefix = real.flatMap(ProgramSandboxProfile.interpreterPrefix(for:))
        var lines = [
            "  it may also read: "
                + ProgramSandboxProfile.readableSummary(interpreterPrefix: prefix).joined(separator: ", ")
        ]
        if let real, real != program.interpreter { lines.append("  its interpreter is really \(real)") }
        return lines
    }

    /// Said under every install summary.
    public static let enforcementNote = "Drawing Room enforces these terms but does not verify them."
}
