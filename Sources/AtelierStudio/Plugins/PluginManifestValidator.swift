import AtelierCore
import Foundation

/// One thing the host found wrong with a manifest, or worth the author's notice.
public struct ManifestFinding: Sendable, Equatable, CustomStringConvertible {
    public enum Severity: String, Sendable, Equatable { case error, warning }

    public var severity: Severity
    /// A JSON Pointer into the manifest.
    public var path: String
    public var message: String

    public init(severity: Severity, path: String, message: String) {
        self.severity = severity
        self.path = path
        self.message = message
    }

    public var description: String { "\(severity.rawValue) \(path.isEmpty ? "/" : path): \(message)" }
}

/// The host's rules for a tier-1 manifest (decision 915), beyond the shape `PluginManifest.read` checks: ids, hosts,
/// ceilings, slots, mappings and patterns. A manifest with an error finding is never installed.
public enum PluginManifestValidator {
    /// The catalog fields a Phase 2 mapping may fill, besides `evidence.<key>`.
    public static let mappingTargets: Set<String> = [
        "itemID", "name", "maker", "pageURL", "category", "description", "identifiers.gtin", "identifiers.mpn",
        "identifiers.asin", "identifiers.sku", "dimensions.width", "dimensions.depth", "dimensions.height",
        "offers.amount", "offers.currency", "photos", "deleted", "affiliateURL",
    ]
    /// How long the manifest's words for a person may be. The owner reads them in the pane, which is the trust gate, so
    /// they are short and plain: no line break or control character, and `termsVersion` fits what a piece records.
    public static let textLimits = (name: 80, version: 40, license: 64, termsVersion: 80, attribution: 200, label: 80)

    /// An error when `text` holds a line break or any control character, or is longer than `limit` characters.
    static func checkText(_ text: String, at path: String, limit: Int, error: (String, String) -> Void) {
        if text.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) {
            error(path, "may not hold a line break or a control character")
        }
        if text.count > limit { error(path, "must be at most \(limit) characters") }
    }

    /// The mappings every feed must give.
    public static let requiredTargets = ["itemID", "name", "pageURL"]

    static let forbiddenHeaders: Set<String> = [
        "host", "content-length", "transfer-encoding", "connection", "upgrade", "te", "trailer", "expect",
    ]

    /// Every finding for `manifest`; `installedIDs` are the plugins already installed, whose ids it may not take.
    public static func validate(_ manifest: PluginManifest, installedIDs: Set<String> = []) -> [ManifestFinding] {
        var findings: [ManifestFinding] = []
        func error(_ path: String, _ message: String) {
            findings.append(ManifestFinding(severity: .error, path: path, message: message))
        }
        func warning(_ path: String, _ message: String) {
            findings.append(ManifestFinding(severity: .warning, path: path, message: message))
        }

        validateIdentity(manifest, installedIDs: installedIDs, error: error)
        validateTerms(manifest, error: error)
        validateNetwork(manifest.network, error: error)
        let settingKeys = validateSettings(manifest.settings, error: error)

        if manifest.tier == 2 {
            validateProgram(manifest, settingKeys: settingKeys, error: error, warning: warning)
            return findings
        }
        if manifest.program != nil { error("/program", "belongs to a tier 2 plugin") }
        guard let feed = manifest.feed else {
            error("/feed", "is required for a tier 1 plugin")
            return findings
        }
        // A plugin that reads the pages the owner sends fetches nothing, so it is the one feed `none` allows (decision 999).
        if manifest.terms.automatedAccess == .none && feed.pages?.from != .user {
            error("/terms/automatedAccess", "none means nothing may fetch this feed; use feed or allowed")
        }
        let hosts = Set(manifest.network.hosts.map(HostNames.normalized))
        validateFeedURL(feed.url, hosts: hosts, settingKeys: settingKeys, error: error)
        for (name, value) in feed.headers.sorted(by: { $0.key < $1.key }) {
            let path = "/feed/headers/\(name)"
            if name.isEmpty || !name.utf8.allSatisfy({ $0.isASCIIAlphanumeric || $0 == 45 }) {
                error(path, "is not a valid header name")
            } else if forbiddenHeaders.contains(name.lowercased()) {
                error(path, "the host sets this header itself")
            }
            if value.contains(where: { $0 == "\n" || $0 == "\r" }) { error(path, "may not hold a line break") }
            validateSlots(in: value, at: path, settingKeys: settingKeys, error: error)
        }
        validateDocumentFeed(feed, manifest: manifest, settingKeys: settingKeys, error: error, warning: warning)
        if let delimiter = feed.delimiter {
            if feed.format == .json || feed.format == .xml {
                error("/feed/delimiter", "applies to a CSV or TSV feed only")
            } else if delimiter.count != 1 || delimiter == "\"" || delimiter == "\n" || delimiter == "\r" {
                error("/feed/delimiter", "must be one character, not a quote or a line break")
            }
        }
        validateFields(feed, error: error)
        let used = slotNames(in: ([feed.url] + feed.headers.values).joined(separator: " ")).union(
            feed.body.map { bodySlots(in: $0, declared: settingKeys) } ?? [])
        for setting in manifest.settings where !used.contains(setting.key) {
            warning("/settings", "\(setting.key) is declared but no URL or header uses it")
        }
        return findings
    }

    /// The interpreters that are shims, which fail inside the sandbox (decision 960): each asks `xcrun` for the real tool,
    /// and `xcrun` needs files the profile does not allow.
    static let shimInterpreters: Set<String> = Set(
        [
            "python", "python3", "pip", "pip3", "git", "clang", "clang++", "gcc", "g++", "make", "swift", "swiftc",
            "xcrun",
        ].map { "/usr/bin/" + $0 })

    /// Whether `path` is a normalized absolute path: no `.`, `..` or empty segment and no control character.
    static func isNormalizedAbsolute(_ path: String) -> Bool {
        guard path.hasPrefix("/"), path.count > 1, !path.hasSuffix("/"), path.utf8.count <= 1024 else { return false }
        guard !path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return false }
        return !path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
            .contains { $0.isEmpty || $0 == "." || $0 == ".." }
    }

    /// Whether `path` is a relative path that stays inside the folder: no leading slash, `.`, `..` or empty segment.
    static func isInsideRelative(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), path.utf8.count <= 256 else { return false }
        guard !path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return false }
        return !path.split(separator: "/", omittingEmptySubsequences: false)
            .contains { $0.isEmpty || $0 == "." || $0 == ".." }
    }

    /// The rules of a tier-2 manifest (decision 960).
    private static func validateProgram(
        _ manifest: PluginManifest, settingKeys: Set<String>, error: (String, String) -> Void,
        warning: (String, String) -> Void
    ) {
        if manifest.feed != nil { error("/feed", "belongs to a tier 1 plugin; a program fetches through the host") }
        if manifest.terms.automatedAccess == .none {
            error("/terms/automatedAccess", "none means nothing may fetch for this plugin; use feed or allowed")
        }
        guard let program = manifest.program else {
            error("/program", "is required for a tier 2 plugin")
            return
        }
        if !isInsideRelative(program.executable) {
            error("/program/executable", "must be a path inside the plugin's folder")
        } else if program.executable == "plugin.json" {
            error("/program/executable", "may not be the manifest")
        }
        if let interpreter = program.interpreter {
            if !isNormalizedAbsolute(interpreter) {
                error("/program/interpreter", "must be an absolute path with no `.`, `..` or empty part")
            } else if !ProgramSandboxProfile.isAllowedInterpreterName(interpreter) {
                error(
                    "/program/interpreter",
                    "must be in /bin, /usr/bin or a Homebrew folder (/opt/homebrew or /usr/local, Cellar, opt or bin)")
            } else if shimInterpreters.contains(interpreter) {
                error(
                    "/program/interpreter",
                    "\(interpreter) is a shim that needs Xcode's tools, which the sandbox denies; name the real interpreter's path"
                )
            }
        }
        if let seconds = program.maxRunSeconds, seconds < 1 || Double(seconds) > PluginCeilings.maxRunSeconds {
            error("/program/maxRunSeconds", "must be 1 to \(Int(PluginCeilings.maxRunSeconds))")
        }
        // The feed's addresses, which `automatedAccess: feed` limits a program to (decision 1153).
        if program.feeds.count > maximumProgramFeeds {
            error("/program/feeds", "may list at most \(maximumProgramFeeds) addresses")
        }
        let hosts = Set(manifest.network.hosts.map(HostNames.normalized))
        for (index, feed) in program.feeds.enumerated() {
            validateFeedURL(feed, hosts: hosts, settingKeys: settingKeys, path: "/program/feeds/\(index)", error: error)
        }
        if manifest.terms.automatedAccess == .feed, program.feeds.isEmpty {
            warning(
                "/program/feeds",
                "the terms allow only the source's feed, and a program may fetch only the addresses listed here; "
                    + "with none it cannot run")
        }
    }

    /// The most feed addresses a program may list.
    public static let maximumProgramFeeds = 10

    /// The largest JSON or XML response parsed: the manifest's, never above the ceiling, and never above `maxBytes`.
    public static func documentLimit(_ network: PluginNetwork) -> Int64 {
        let own = network.maxDocumentBytes.flatMap { $0 > 0 ? $0 : nil } ?? PluginCeilings.maxDocumentBytes
        return min(own, PluginCeilings.maxDocumentBytes, effectiveLimits(network).maxBytes)
    }

    /// The limits a run takes: the manifest's, else the defaults, never above a ceiling.
    public static func effectiveLimits(
        _ network: PluginNetwork
    ) -> (requestsPerSecond: Double, maxBytes: Int64, maxRecords: Int, timeoutSeconds: Double) {
        func positive<T: Comparable & SignedNumeric>(_ value: T?, _ fallback: T, _ ceiling: T) -> T {
            guard let value, value > 0 else { return fallback }
            return min(value, ceiling)
        }
        return (
            positive(
                network.requestsPerSecond, PluginCeilings.defaultRequestsPerSecond, PluginCeilings.requestsPerSecond),
            positive(network.maxBytes, PluginCeilings.defaultMaxBytes, PluginCeilings.maxBytes),
            positive(network.maxRecords, PluginCeilings.defaultMaxRecords, PluginCeilings.maxRecords),
            positive(network.timeoutSeconds, PluginCeilings.defaultTimeoutSeconds, PluginCeilings.timeoutSeconds)
        )
    }

    // MARK: Identity, terms, network, settings

    private static func validateIdentity(
        _ manifest: PluginManifest, installedIDs: Set<String>, error: (String, String) -> Void
    ) {
        if !CatalogHeader.isValidSource(manifest.id) {
            error("/id", "must be 1 to \(CatalogHeader.maximumSourceLength) of a-z, 0-9 and hyphen")
        } else if manifest.id == MadeUpFeedReader.source {
            error("/id", "\(MadeUpFeedReader.source) is the built-in source's name")
        } else if installedIDs.contains(manifest.id) {
            error("/id", "a plugin with this id is installed; remove it first")
        }
        if manifest.name.trimmingCharacters(in: .whitespaces).isEmpty { error("/name", "must not be empty") }
        if manifest.version.trimmingCharacters(in: .whitespaces).isEmpty { error("/version", "must not be empty") }
        checkText(manifest.name, at: "/name", limit: textLimits.name, error: error)
        checkText(manifest.version, at: "/version", limit: textLimits.version, error: error)
        checkText(manifest.license, at: "/license", limit: textLimits.license, error: error)
        if manifest.license.trimmingCharacters(in: .whitespaces).isEmpty {
            error("/license", "must name the plugin's license as an SPDX expression")
        } else if manifest.license.count > 64 {
            error("/license", "must be at most 64 characters")
        }
        if manifest.tier != 1 && manifest.tier != 2 { error("/tier", "must be 1 or 2") }
    }

    private static func validateTerms(_ manifest: PluginManifest, error: (String, String) -> Void) {
        let terms = manifest.terms
        if terms.termsVersion.trimmingCharacters(in: .whitespaces).isEmpty {
            error("/terms/termsVersion", "must not be empty")
        }
        checkText(terms.termsVersion, at: "/terms/termsVersion", limit: textLimits.termsVersion, error: error)
        if let attribution = terms.attribution {
            if attribution.trimmingCharacters(in: .whitespaces).isEmpty {
                error("/terms/attribution", "must not be empty when given")
            }
            checkText(attribution, at: "/terms/attribution", limit: textLimits.attribution, error: error)
        }
        if let days = terms.refreshDays, days < 1 { error("/terms/refreshDays", "must be at least 1") }
        if let days = terms.removalDeadlineDays, days < 1 {
            error("/terms/removalDeadlineDays", "must be at least 1")
        }
    }

    private static func validateNetwork(_ network: PluginNetwork, error: (String, String) -> Void) {
        if network.hosts.isEmpty { error("/network/hosts", "must name at least one host") }
        var seen: Set<String> = []
        for (index, host) in network.hosts.enumerated() {
            let path = "/network/hosts/\(index)"
            if let problem = HostNames.declarationProblem(host) {
                error(path, "\(host.isEmpty ? "the host" : host) \(problem)")
            } else if !seen.insert(host).inserted {
                error(path, "\(host) is declared twice")
            }
        }
        if let rate = network.requestsPerSecond, rate <= 0 || rate > PluginCeilings.requestsPerSecond {
            error("/network/requestsPerSecond", "must be above 0 and at most \(Int(PluginCeilings.requestsPerSecond))")
        }
        if let bytes = network.maxBytes, bytes <= 0 || bytes > PluginCeilings.maxBytes {
            error("/network/maxBytes", "must be above 0 and at most \(PluginCeilings.maxBytes)")
        }
        if let records = network.maxRecords, records <= 0 || records > PluginCeilings.maxRecords {
            error("/network/maxRecords", "must be above 0 and at most \(PluginCeilings.maxRecords)")
        }
        if let bytes = network.maxDocumentBytes, bytes <= 0 || bytes > PluginCeilings.maxDocumentBytes {
            error("/network/maxDocumentBytes", "must be above 0 and at most \(PluginCeilings.maxDocumentBytes)")
        }
        if let seconds = network.timeoutSeconds, seconds <= 0 || seconds > PluginCeilings.timeoutSeconds {
            error("/network/timeoutSeconds", "must be above 0 and at most \(Int(PluginCeilings.timeoutSeconds))")
        }
    }

    /// The declared keys; each key that breaks the pattern or repeats is an error.
    private static func validateSettings(_ settings: [PluginSetting], error: (String, String) -> Void) -> Set<String> {
        var keys: Set<String> = []
        for (index, setting) in settings.enumerated() {
            let path = "/settings/\(index)/key"
            guard isSettingKey(setting.key) else {
                error(path, "must be a letter then up to 31 letters or digits")
                continue
            }
            if !keys.insert(setting.key).inserted { error(path, "\(setting.key) is declared twice") }
            if setting.label.trimmingCharacters(in: .whitespaces).isEmpty {
                error("/settings/\(index)/label", "must not be empty")
            }
            checkText(setting.label, at: "/settings/\(index)/label", limit: textLimits.label, error: error)
        }
        return keys
    }

    static func isSettingKey(_ key: String) -> Bool {
        guard let first = key.utf8.first, first.isASCIILetter, key.utf8.count <= 32 else { return false }
        return key.utf8.allSatisfy { $0.isASCIIAlphanumeric }
    }

    // MARK: The feed's URL and slots

    private static let slotPattern = try! NSRegularExpression(pattern: "\\{([^{}]*)\\}")

    /// The names in every `{name}` slot of `text`.
    static func slotNames(in text: String) -> Set<String> {
        let range = NSRange(text.startIndex..., in: text)
        return Set(
            slotPattern.matches(in: text, range: range).compactMap { match in
                Range(match.range(at: 1), in: text).map { String(text[$0]) }
            })
    }

    private static func validateSlots(
        in text: String, at path: String, settingKeys: Set<String>, error: (String, String) -> Void
    ) {
        for name in slotNames(in: text).sorted() where !settingKeys.contains(name) {
            error(path, "the slot {\(name)} names no declared setting")
        }
        let stripped = slotPattern.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        if stripped.contains("{") || stripped.contains("}") { error(path, "has an unmatched brace") }
    }

    private static func validateFeedURL(
        _ text: String, hosts: Set<String>, settingKeys: Set<String>, path: String = "/feed/url",
        error: (String, String) -> Void
    ) {
        guard let schemeEnd = text.range(of: "://") else {
            error(path, "must be an https address")
            return
        }
        let scheme = String(text[..<schemeEnd.lowerBound])
        if scheme.contains("{") { error(path, "a slot in the scheme is refused") }
        let rest = text[schemeEnd.upperBound...]
        let authority = rest.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        if authority.contains("{") || authority.contains("}") {
            error(path, "a slot in the host or port is refused")
            return
        }
        validateSlots(in: text, at: path, settingKeys: settingKeys, error: error)
        guard scheme.lowercased() == "https" else {
            error(path, "must be https")
            return
        }
        if authority.contains("@") {
            error(path, "may not carry a user name or password")
            return
        }
        var host = String(authority)
        if let colon = host.firstIndex(of: ":") {
            let port = host[host.index(after: colon)...]
            host = String(host[..<colon])
            if port != "443" { error(path, "may use port 443 only") }
        }
        if HostNames.isIPLiteral(host) {
            error(path, "may not name an IP address")
        } else if !hosts.contains(HostNames.normalized(host)) {
            error(path, "the host \(host) is not in network.hosts")
        }
        let placeholder = slotPattern.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "x")
        if URL(string: placeholder) == nil { error(path, "is not a valid address") }
        if text.contains("#") { error(path, "may not carry a fragment") }
    }

    // MARK: Field mappings

    private static func validateFields(_ feed: PluginFeed, error: (String, String) -> Void) {
        let required: [String]
        switch feed.pages?.from {
        case .sitemap?: required = []
        case .feed?: required = ["pageURL"]
        case .user?: required = []
        case nil: required = requiredTargets
        }
        for target in required where feed.fields[target] == nil {
            error("/feed/fields/\(target)", "must be mapped")
        }
        let isDocument = feed.format == .json || feed.format == .xml
        for (target, mapping) in feed.fields.sorted(by: { $0.key < $1.key }) {
            let path = "/feed/fields/\(target)"
            guard isTarget(target) else {
                error(path, "is not a field this version fills")
                continue
            }
            if target == "deleted" && feed.pages != nil { error(path, "deleted does not apply to pages") }
            if isDocument {
                let names: [String]
                switch mapping {
                case .column(let name): names = [name]
                case .spec(let spec):
                    names =
                        (spec.column.map { [$0] } ?? []) + (spec.columns ?? [])
                        + ((spec.template.flatMap { try? FieldTemplate($0) })?.placeholders ?? [])
                }
                for name in names { validatePath(name, in: feed.format, at: path, allowEmpty: false, error: error) }
            }
            guard case .spec(let spec) = mapping else {
                if case .column(let name) = mapping, name.trimmingCharacters(in: .whitespaces).isEmpty {
                    error(path, "names an empty column")
                }
                continue
            }
            let sources = [spec.column != nil, spec.columns != nil, spec.constant != nil, spec.template != nil]
                .filter { $0 }.count
            if sources != 1 { error(path, "must name exactly one of column, columns, constant or template") }
            if let template = spec.template { validateTemplate(template, target: target, at: path, error: error) }
            if spec.columns?.isEmpty == true { error(path, "columns must not be empty") }
            if let join = spec.join {
                validateJoin(join, spec: spec, target: target, at: path, error: error)
            } else if spec.columns != nil && target != "photos" {
                error(path, "columns apply to photos only, or to itemID with a join")
            }
            if spec.split != nil && target != "photos" { error(path, "split applies to photos only") }
            if spec.unit != nil && !target.hasPrefix("dimensions.") { error(path, "unit applies to a dimension only") }
            if spec.split?.isEmpty == true { error(path, "split must not be empty") }
            if let group = spec.group, group < 0 { error(path, "group must not be negative") }
            if spec.group != nil && spec.pattern == nil { error(path, "group needs a pattern") }
            if let pattern = spec.pattern { validatePattern(pattern, group: spec.group, at: path, error: error) }
        }
    }

    /// A `join` (decision 1009): on `itemID` alone, over two or more `columns`, with 1 to 4 characters and no
    /// whitespace.
    private static func validateJoin(
        _ join: String, spec: FieldSpec, target: String, at path: String, error: (String, String) -> Void
    ) {
        if target != FieldSpec.joinTarget { error(path, "join applies to \(FieldSpec.joinTarget) only") }
        if join.isEmpty || join.count > FieldSpec.maximumJoinLength
            || join.unicodeScalars.contains(where: {
                CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
            })
        {
            error(
                path,
                "join must be 1 to \(FieldSpec.maximumJoinLength) characters with no whitespace or control character")
        }
        if (spec.columns?.count ?? 0) < 2 { error(path, "join needs columns naming two or more") }
    }

    /// A `template` (decision 1100): on an address field alone, at most `FieldSpec.maximumTemplateLength` characters
    /// and `FieldSpec.maximumTemplatePlaceholders` placeholders, at least one, braces balanced, and starting with
    /// `https://` and a literal host followed by `/`, so no value it reads can choose the scheme, the host or a user name.
    static func validateTemplate(
        _ text: String, target: String, at path: String, error: (String, String) -> Void
    ) {
        if !FieldSpec.templateTargets.contains(target) {
            error(path, "template applies to \(FieldSpec.templateTargetList) only")
        }
        if text.count > FieldSpec.maximumTemplateLength {
            error(path, "template is longer than \(FieldSpec.maximumTemplateLength) characters")
        }
        let template: FieldTemplate
        do { template = try FieldTemplate(text) } catch let problem {
            error(path, "template \(problem)")
            return
        }
        let count = template.placeholders.count
        if count == 0 { error(path, "template has no placeholder; use constant for fixed text") }
        if count > FieldSpec.maximumTemplatePlaceholders {
            error(path, "template has more than \(FieldSpec.maximumTemplatePlaceholders) placeholders")
        }
        let prefix = template.literalPrefix
        let scheme = "https://"
        let authority = prefix.hasPrefix(scheme) ? prefix.dropFirst(scheme.count).prefix { $0 != "/" } : ""
        let host = HostNames.normalized(String(authority))
        if !prefix.hasPrefix(scheme) || authority.isEmpty || authority.count == prefix.count - scheme.count
            || authority.contains(where: { "@?#%:\\{}".contains($0) }) || host.isEmpty || HostNames.isIPLiteral(host)
            || URL(string: scheme + authority + "/")?.host == nil
        {
            error(path, "template must start with https:// and a host named by name, then /, before any placeholder")
        }
    }

    /// A path of the feed's own language, with an attribute step only where the format has attributes.
    static func validatePath(
        _ text: String, in format: PluginFeed.Format, at path: String, allowEmpty: Bool,
        error report: (String, String) -> Void
    ) {
        if text.isEmpty {
            if !allowEmpty { report(path, "names an empty path") }
            return
        }
        do {
            let parsed = try RecordPath(text)
            if parsed.readsAnAttribute && format != .xml { report(path, "an @attribute step applies to XML only") }
        } catch {
            report(path, "the path \(error)")
        }
    }

    private static func isTarget(_ target: String) -> Bool {
        if mappingTargets.contains(target) { return true }
        guard target.hasPrefix("evidence.") else { return false }
        let key = target.dropFirst("evidence.".count)
        return !key.isEmpty && key.utf8.count <= 32
            && key.utf8.allSatisfy { $0.isASCIIAlphanumeric || $0 == 95 || $0 == 45 }
    }

    /// A pattern the translator may run: short, compiling, with the capture group asked for, and none of the shapes
    /// that make a matcher backtrack without end.
    private static func validatePattern(
        _ pattern: String, group: Int?, at path: String, error: (String, String) -> Void
    ) {
        guard pattern.count <= PluginCeilings.patternLength else {
            error(path, "the pattern is longer than \(PluginCeilings.patternLength) characters")
            return
        }
        if let problem = PatternShape.problem(in: pattern) {
            error(path, "the pattern \(problem)")
            return
        }
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            error(path, "the pattern does not compile")
            return
        }
        let wanted = group ?? (expression.numberOfCaptureGroups > 0 ? 1 : 0)
        if wanted > expression.numberOfCaptureGroups {
            error(
                path, "the pattern has \(expression.numberOfCaptureGroups) capture groups; group \(wanted) is asked for"
            )
        }
    }
}

extension UInt8 {
    var isASCIILetter: Bool { (self >= 65 && self <= 90) || (self >= 97 && self <= 122) }
    var isASCIIAlphanumeric: Bool { isASCIILetter || (self >= 48 && self <= 57) }
}

// MARK: Documents, bodies, pagination and pages (decisions 940 to 945)

extension PluginManifestValidator {
    /// The largest request body a manifest may write, as sent.
    public static let maximumBodyBytes = 64 * 1024

    private static let queryName = try! NSRegularExpression(pattern: "^[A-Za-z_][A-Za-z0-9_.-]{0,31}$")
    private static let bodySlot = try! NSRegularExpression(pattern: "\\{([A-Za-z][A-Za-z0-9]{0,31})\\}")

    /// The declared setting names in the `{key}` slots of `value`'s strings (an object's keys are not read).
    static func bodySlots(in value: PluginJSON, declared: Set<String>) -> Set<String> {
        switch value {
        case .string(let text):
            let range = NSRange(text.startIndex..., in: text)
            return Set(
                bodySlot.matches(in: text, range: range).compactMap { match in
                    Range(match.range(at: 1), in: text).map { String(text[$0]) }.flatMap {
                        declared.contains($0) ? $0 : nil
                    }
                })
        case .array(let items): return items.reduce(into: []) { $0.formUnion(bodySlots(in: $1, declared: declared)) }
        case .object(let fields):
            return fields.values.reduce(into: []) { $0.formUnion(bodySlots(in: $1, declared: declared)) }
        default: return []
        }
    }

    static func validateDocumentFeed(
        _ feed: PluginFeed, manifest: PluginManifest, settingKeys: Set<String>, error: (String, String) -> Void,
        warning: (String, String) -> Void = { _, _ in }
    ) {
        let isDocument = feed.format == .json || feed.format == .xml
        let isSitemap = feed.pages?.from == .sitemap
        let isUser = feed.pages?.from == .user
        if isDocument {
            if let rowPath = feed.rowPath {
                validatePath(rowPath, in: feed.format, at: "/feed/rowPath", allowEmpty: false, error: error)
            } else if !isSitemap && !isUser {
                error("/feed/rowPath", "is required for a JSON or XML feed")
            }
        } else {
            if feed.rowPath != nil { error("/feed/rowPath", "applies to a JSON or XML feed only") }
            if feed.errorPath != nil { error("/feed/errorPath", "applies to a JSON or XML feed only") }
            if feed.method == .post || feed.body != nil {
                error("/feed/method", "a POST and its body apply to a JSON or XML feed only")
            }
        }
        if let errorPath = feed.errorPath {
            validatePath(errorPath, in: feed.format, at: "/feed/errorPath", allowEmpty: false, error: error)
        }
        switch (feed.method ?? .get, feed.body) {
        case (.get, .some): error("/feed/body", "needs method POST")
        case (.post, nil): error("/feed/body", "a POST needs a body")
        case (.post, .object(let fields)?):
            let sent = try? ContractCoding.encoder.encode(PluginJSON.object(fields))
            if (sent?.count ?? 0) > maximumBodyBytes { error("/feed/body", "is larger than 64 KiB") }
        case (.post, _?): error("/feed/body", "must be a JSON object")
        case (.get, nil): break
        }
        if let body = feed.body { warnOfSlotsInQueries(body, settingKeys: settingKeys, warning: warning) }
        if let pagination = feed.pagination {
            validatePagination(pagination, feed: feed, manifest: manifest, error: error)
        }
        if let pages = feed.pages { validatePages(pages, feed: feed, manifest: manifest, error: error) }
    }

    /// A `{name}` in text that has braces of its own, such as a GraphQL query, is a slot when `name` is a declared
    /// setting, so a selection written `{id}` with no spaces would be filled from a setting called `id`.
    private static func warnOfSlotsInQueries(
        _ value: PluginJSON, settingKeys: Set<String>, warning: (String, String) -> Void
    ) {
        switch value {
        case .string(let text):
            // A slot inside a string literal of the query (`pid: "{pid}"`) is plainly meant; one outside is suspect.
            var slots: Set<String> = []
            let range = NSRange(text.startIndex..., in: text)
            for match in bodySlot.matches(in: text, range: range) {
                guard let whole = Range(match.range, in: text), let name = Range(match.range(at: 1), in: text),
                    settingKeys.contains(String(text[name]))
                else { continue }
                let insideString = text[..<whole.lowerBound].filter { $0 == "\"" }.count % 2 == 1
                if !insideString { slots.insert(String(text[name])) }
            }
            guard !slots.isEmpty else { return }
            let stripped = slots.reduce(text) { $0.replacingOccurrences(of: "{\($1)}", with: "") }
            if stripped.contains("{") || stripped.contains("}") {
                warning(
                    "/feed/body",
                    "\(slots.sorted().map { "{\($0)}" }.joined(separator: ", ")) sits in text with braces of its own, "
                        + "such as a GraphQL query; it is filled from the setting, so write a selection of that name "
                        + "with spaces, `{ name }`, or rename the setting")
            }
        case .array(let items):
            for item in items { warnOfSlotsInQueries(item, settingKeys: settingKeys, warning: warning) }
        case .object(let fields):
            for item in fields.values { warnOfSlotsInQueries(item, settingKeys: settingKeys, warning: warning) }
        default: break
        }
    }

    private static func validatePagination(
        _ pagination: PluginPagination, feed: PluginFeed, manifest: PluginManifest, error: (String, String) -> Void
    ) {
        let base = "/feed/pagination"
        if pagination.maxPages < 1 || pagination.maxPages > PluginCeilings.maxFeedPages {
            error("\(base)/maxPages", "must be 1 to \(PluginCeilings.maxFeedPages)")
        }
        if manifest.network.maxRecords == nil {
            error("/network/maxRecords", "must be written when the feed is paginated")
        }
        let isDocument = feed.format == .json || feed.format == .xml
        func forbid(_ key: String, _ present: Bool) {
            if present { error("\(base)/\(key)", "does not apply to \(pagination.type.rawValue)") }
        }
        func target(_ key: String, _ value: String?) {
            guard let value else { return }
            if pagination.in == .body {
                validatePath(value, in: feed.format, at: "\(base)/\(key)", allowEmpty: false, error: error)
                if let steps = try? RecordPath(value).steps,
                    steps.isEmpty || steps.contains(where: { if case .name = $0 { false } else { true } })
                {
                    error("\(base)/\(key)", "must be dotted names into the body")
                }
            } else if queryName.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) == nil {
                error("\(base)/\(key)", "must be a query parameter name")
            }
        }
        switch pagination.type {
        case .linkHeader:
            forbid("path", pagination.path != nil)
            forbid("param", pagination.param != nil)
            forbid("tokenPath", pagination.tokenPath != nil)
        case .nextURLPath:
            if let path = pagination.path {
                validatePath(path, in: feed.format, at: "\(base)/path", allowEmpty: false, error: error)
            } else {
                error("\(base)/path", "is required for next-url-path")
            }
            if !isDocument { error(base, "next-url-path reads a JSON or XML response") }
            forbid("param", pagination.param != nil)
            forbid("tokenPath", pagination.tokenPath != nil)
        case .offset, .page, .token:
            if pagination.param == nil { error("\(base)/param", "is required for \(pagination.type.rawValue)") }
            target("param", pagination.param)
            target("sizeParam", pagination.sizeParam)
            forbid("path", pagination.path != nil)
            if pagination.type == .token {
                if let tokenPath = pagination.tokenPath {
                    validatePath(tokenPath, in: feed.format, at: "\(base)/tokenPath", allowEmpty: false, error: error)
                } else {
                    error("\(base)/tokenPath", "is required for token")
                }
                if !isDocument { error(base, "token reads a JSON or XML response") }
                forbid("size", pagination.size != nil)
                forbid("sizeParam", pagination.sizeParam != nil)
            } else {
                forbid("tokenPath", pagination.tokenPath != nil)
            }
        }
        if pagination.type != .page { forbid("start", pagination.start != nil) }
        if let total = pagination.totalPath {
            if pagination.type == .offset {
                validatePath(total, in: feed.format, at: "\(base)/totalPath", allowEmpty: false, error: error)
                if !isDocument { error(base, "totalPath reads a JSON or XML response") }
            } else {
                forbid("totalPath", true)
            }
        }
        if let size = pagination.size, size < 1 || size > 10_000 { error("\(base)/size", "must be 1 to 10000") }
        if pagination.sizeParam != nil && pagination.size == nil {
            error("\(base)/sizeParam", "needs a size to send")
        }
        if let start = pagination.start, start < 0 { error("\(base)/start", "must not be negative") }
        if pagination.in == .body && (feed.method ?? .get) != .post {
            error("\(base)/in", "body needs method POST")
        }
        if feed.pages != nil { error(base, "pagination and pages do not combine") }
    }

    private static func validatePages(
        _ pages: PluginPages, feed: PluginFeed, manifest: PluginManifest, error: (String, String) -> Void
    ) {
        let base = "/feed/pages"
        if pages.maxPages < 1 || pages.maxPages > PluginCeilings.maxCrawledPages {
            error("\(base)/maxPages", "must be 1 to \(PluginCeilings.maxCrawledPages)")
        }
        if pages.from == .user {
            // The pages the owner sends: nothing is fetched, and the mappings read the page's JSON-LD product as one
            // JSON record (decision 999).
            if feed.format != .json { error("/feed/format", "the pages you send are read as json") }
            if feed.rowPath != nil { error("/feed/rowPath", "a sent page's product is its one record") }
            if feed.errorPath != nil { error("/feed/errorPath", "nothing is fetched for the pages you send") }
            if !feed.headers.isEmpty { error("/feed/headers", "nothing is fetched for the pages you send") }
            if (feed.method ?? .get) != .get || feed.body != nil {
                error("/feed/method", "nothing is fetched for the pages you send")
            }
            return
        }
        if manifest.terms.automatedAccess != .allowed {
            error("/terms/automatedAccess", "reading pages is a crawl and needs allowed")
        }
        if manifest.network.maxRecords == nil { error("/network/maxRecords", "must be written when pages are read") }
        if pages.from == .sitemap && feed.format != .xml { error("/feed/format", "a sitemap is xml") }
        if (feed.method ?? .get) != .get { error("/feed/method", "a page crawl only reads with GET") }
    }
}

/// The shapes a pattern may not take, since the host runs patterns it did not write: a backreference, a lookaround, and
/// a quantified group that holds a quantifier or an alternative, and more than one unbounded repeat anywhere, which are
/// how a matcher backtracks without end.
enum PatternShape {
    /// Why `pattern` is refused, as a clause that continues "the pattern …", or `nil`.
    static func problem(in pattern: String) -> String? {
        let characters = Array(pattern)
        // Per open group: whether it holds a quantifier or an alternative.
        var stack: [Bool] = []
        var unbounded = 0
        var index = 0
        while index < characters.count {
            let character = characters[index]
            switch character {
            case "\\":
                if index + 1 < characters.count {
                    let next = characters[index + 1]
                    if next.isNumber && next != "0" { return "uses a backreference" }
                    if next == "k" { return "uses a named backreference" }
                }
                index += 2
                continue
            case "[":
                // A class: skip to its closing bracket, honoring escapes and a leading `]`.
                index += 1
                if index < characters.count, characters[index] == "^" { index += 1 }
                if index < characters.count, characters[index] == "]" { index += 1 }
                while index < characters.count, characters[index] != "]" {
                    index += characters[index] == "\\" ? 2 : 1
                }
                index += 1
                continue
            case "(":
                if index + 2 < characters.count, characters[index + 1] == "?" {
                    let kind = characters[index + 2]
                    if kind == "=" || kind == "!" { return "uses a lookahead" }
                    if kind == "<", index + 3 < characters.count,
                        characters[index + 3] == "=" || characters[index + 3] == "!"
                    {
                        return "uses a lookbehind"
                    }
                }
                stack.append(false)
            case "*", "+", "?", "{":
                if character == "{" && !isQuantifierBrace(characters, at: index) { break }
                // A `?` right after a quantifier makes it lazy; it is not a second quantifier.
                if character == "?", index > 0, "*+?}".contains(characters[index - 1]) { break }
                // The `?` that opens a group's kind, as in `(?:`, is not a quantifier either.
                if character == "?", index > 0, characters[index - 1] == "(" { break }
                if !stack.isEmpty { stack[stack.count - 1] = true }
                // `.*.*.*x` backtracks in polynomial time without any group: one unbounded repeat is the most a
                // pattern gets, whatever surrounds it.
                if character == "*" || character == "+" || (character == "{" && isUnboundedBrace(characters, at: index))
                {
                    unbounded += 1
                    if unbounded > 1 { return "has more than one unbounded repeat (`*`, `+` or `{n,}`)" }
                }
            case "|":
                if !stack.isEmpty { stack[stack.count - 1] = true }
            case ")":
                let complex = stack.popLast() ?? false
                if index + 1 < characters.count {
                    let next = characters[index + 1]
                    let quantified =
                        next == "*" || next == "+" || next == "?"
                        || (next == "{" && isQuantifierBrace(characters, at: index + 1))
                    if quantified && complex { return "repeats a group that holds a quantifier or an alternative" }
                }
                // What a group holds is held by the group around it too.
                if complex, !stack.isEmpty { stack[stack.count - 1] = true }
            default:
                break
            }
            index += 1
        }
        return nil
    }

    /// Whether the `{` at `index` opens `{n,}`, a repeat with no upper bound.
    private static func isUnboundedBrace(_ characters: [Character], at index: Int) -> Bool {
        guard isQuantifierBrace(characters, at: index),
            let close = characters[index...].firstIndex(of: "}")
        else { return false }
        return characters[close - 1] == ","
    }

    /// Whether the `{` at `index` opens `{n}`, `{n,}` or `{n,m}`.
    private static func isQuantifierBrace(_ characters: [Character], at index: Int) -> Bool {
        var cursor = index + 1
        var digits = 0
        while cursor < characters.count, characters[cursor].isNumber {
            cursor += 1
            digits += 1
        }
        guard digits > 0 else { return false }
        if cursor < characters.count, characters[cursor] == "," {
            cursor += 1
            while cursor < characters.count, characters[cursor].isNumber { cursor += 1 }
        }
        return cursor < characters.count && characters[cursor] == "}"
    }
}
