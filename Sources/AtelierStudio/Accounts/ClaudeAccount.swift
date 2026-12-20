import Foundation

/// The Claude account the `claude` CLI is signed in to, as `claude auth status --json` prints it (decision 1181): the
/// account the studio's Claude calls bill to. Every field is optional, and a field the CLI adds later is ignored. Read
/// only from that command's output, never from a CLI's credential or configuration files.
public struct ClaudeAccount: Sendable, Equatable {
    public var loggedIn: Bool?
    /// How the CLI is signed in: `claude.ai` for a subscription login.
    public var authMethod: String?
    /// Who serves the calls: `firstParty` for Anthropic's own API.
    public var apiProvider: String?
    public var email: String?
    public var orgName: String?
    public var orgID: String?
    /// The subscription, such as `max`.
    public var subscriptionType: String?
    /// The plan within it, such as `max_20x`.
    public var planTier: String?
    public var loginExpiresAt: Date?

    public init(
        loggedIn: Bool? = nil, authMethod: String? = nil, apiProvider: String? = nil, email: String? = nil,
        orgName: String? = nil, orgID: String? = nil, subscriptionType: String? = nil, planTier: String? = nil,
        loginExpiresAt: Date? = nil
    ) {
        self.loggedIn = loggedIn
        self.authMethod = authMethod
        self.apiProvider = apiProvider
        self.email = email
        self.orgName = orgName
        self.orgID = orgID
        self.subscriptionType = subscriptionType
        self.planTier = planTier
        self.loginExpiresAt = loginExpiresAt
    }

    /// The account in `output`, the command's JSON object, or nil when it is not one. A field of another type than
    /// expected is left out rather than failing the whole.
    public static func parse(_ output: Data) -> ClaudeAccount? {
        // The object may follow a line of other text; read from its first brace.
        guard let start = output.firstIndex(of: UInt8(ascii: "{")),
            let object = try? JSONSerialization.jsonObject(with: output[start...]) as? [String: Any]
        else { return nil }
        func text(_ key: String) -> String? {
            (object[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        return ClaudeAccount(
            loggedIn: object["loggedIn"] as? Bool, authMethod: text("authMethod"), apiProvider: text("apiProvider"),
            email: text("email"), orgName: text("orgName"), orgID: text("orgId"),
            subscriptionType: text("subscriptionType"), planTier: text("planTier"),
            loginExpiresAt: text("loginExpiresAt").flatMap(Self.date))
    }

    /// An ISO 8601 date, with or without fractional seconds.
    static func date(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    /// Whether the calls bill to a Claude subscription: a `claude.ai` login.
    public var billsSubscription: Bool { authMethod == "claude.ai" }
}

/// What reading the account found.
public enum ClaudeAccountStatus: Sendable, Equatable {
    /// The CLI is signed in.
    case signedIn(ClaudeAccount)
    /// The CLI answered and is not signed in.
    case signedOut
    /// No `claude` CLI was found, or it could not be run.
    case noCLI
    /// The CLI ran and its answer could not be read, with what went wrong.
    case unreadable(String)
}

/// Reads the Claude account behind a seam (decision 1181): `claude auth status --json` through
/// `AtelierStudioModels` in the app, `StandInClaudeAccountReader` in tests and screenshots.
public protocol ClaudeAccountReading: Sendable {
    func read() async -> ClaudeAccountStatus
}

/// A made-up account for tests and screenshots: `someone@example.com` at "Example Org" on Max 20×, or whatever
/// `status` says.
public struct StandInClaudeAccountReader: ClaudeAccountReading {
    public var status: ClaudeAccountStatus

    public init(status: ClaudeAccountStatus = .signedIn(StandInClaudeAccountReader.madeUpAccount)) {
        self.status = status
    }

    /// The made-up account: no real person's address, a made-up organization, a login that expires on
    /// 2027-01-19 at 18:00 UTC.
    public static let madeUpAccount = ClaudeAccount(
        loggedIn: true, authMethod: "claude.ai", apiProvider: "firstParty", email: "someone@example.com",
        orgName: "Example Org", orgID: "00000000-0000-0000-0000-000000000000", subscriptionType: "max",
        planTier: "max_20x", loginExpiresAt: Date(timeIntervalSince1970: 1_800_381_600))

    public func read() async -> ClaudeAccountStatus { status }
}

/// The account in words, for Settings' Accounts pane (decision 1181).
public enum ClaudeAccountText {
    /// What to do when there is no account to show: the app never signs in itself.
    public static let signInHint = "Run `claude auth login` in Terminal to sign in, then press Refresh."

    /// The plan in words: `max_20x` is "Max 20×", `pro` is "Pro"; the tier when there is one, else the subscription.
    public static func plan(_ account: ClaudeAccount) -> String? {
        guard let raw = account.planTier ?? account.subscriptionType else { return nil }
        let words = raw.split(whereSeparator: { $0 == "_" || $0 == "-" || $0 == " " }).map { word -> String in
            let text = String(word)
            if text.count > 1, text.last == "x" || text.last == "X", text.dropLast().allSatisfy(\.isNumber) {
                return "\(text.dropLast())×"
            }
            return text.prefix(1).uppercased() + text.dropFirst()
        }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    /// How the calls are billed: through the subscription for a `claude.ai` login, else per token through the API.
    public static func billing(_ account: ClaudeAccount) -> String {
        if account.billsSubscription {
            return "Claude calls are billed through this Claude subscription, not per token."
        }
        let provider: String
        switch account.apiProvider {
        case nil, "firstParty"?: provider = "the Anthropic API or Console"
        case "bedrock"?: provider = "Amazon Bedrock"
        case "vertex"?: provider = "Google Vertex AI"
        case let other?: provider = other
        }
        return "Claude calls are billed per token through \(provider)."
    }

    /// When the login expires, or expired, in `timeZone`.
    public static func expiry(_ account: ClaudeAccount, now: Date, timeZone: TimeZone = .current) -> String? {
        guard let date = account.loginExpiresAt else { return nil }
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: "en_US"))
        style.timeZone = timeZone
        let words = date.formatted(style)
        return date > now ? "The login expires \(words)." : "The login expired \(words); sign in again."
    }

    /// The status's one line when there is no account to show.
    public static func unavailable(_ status: ClaudeAccountStatus) -> String? {
        switch status {
        case .signedIn: nil
        case .signedOut: "The claude CLI is not signed in. \(signInHint)"
        case .noCLI:
            "No claude CLI was found on this Mac. Install Claude Code, then run `claude auth login` in Terminal and "
                + "press Refresh."
        case .unreadable(let reason): "The claude CLI's sign-in could not be read (\(reason)). \(signInHint)"
        }
    }
}
