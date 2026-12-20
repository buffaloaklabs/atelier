import Foundation
import Testing

@testable import AtelierStudio

/// The Claude account read from `claude auth status --json`'s made-up output, and its words (decision 1181). No test
/// runs the real `claude`, and every address is made up.
struct ClaudeAccountTests {
    static let signedIn = Data(
        """
        {"loggedIn": true, "authMethod": "claude.ai", "apiProvider": "firstParty", "email": "someone@example.com",
         "orgName": "Example Org", "orgId": "00000000-0000-0000-0000-000000000000", "subscriptionType": "max",
         "planTier": "max_20x", "loginExpiresAt": "2027-01-19T18:00:00.000Z", "someLaterField": {"nested": 1}}
        """.utf8)

    @Test func everyFieldIsRead() throws {
        let account = try #require(ClaudeAccount.parse(Self.signedIn))
        #expect(account == StandInClaudeAccountReader.madeUpAccount)
        #expect(account.billsSubscription)
    }

    @Test func everyFieldIsOptionalAndAWrongTypeIsLeftOut() throws {
        let account = try #require(
            ClaudeAccount.parse(Data(#"{"email": 7, "planTier": "pro", "loginExpiresAt": "soon"}"#.utf8)))
        #expect(account == ClaudeAccount(planTier: "pro"))
        #expect(ClaudeAccount.parse(Data("{}".utf8)) == ClaudeAccount())
    }

    @Test func aDateWithoutFractionalSecondsReads() throws {
        let account = try #require(ClaudeAccount.parse(Data(#"{"loginExpiresAt": "2027-01-19T18:00:00Z"}"#.utf8)))
        #expect(account.loginExpiresAt == StandInClaudeAccountReader.madeUpAccount.loginExpiresAt)
    }

    @Test func textBeforeTheObjectIsSkippedAndNoObjectIsNil() {
        #expect(ClaudeAccount.parse(Data("warning: something\n{\"loggedIn\": false}".utf8))?.loggedIn == false)
        #expect(ClaudeAccount.parse(Data("Not logged in".utf8)) == nil)
        #expect(ClaudeAccount.parse(Data("[1, 2]".utf8)) == nil)
    }

    @Test func thePlanInWords() {
        #expect(ClaudeAccountText.plan(ClaudeAccount(subscriptionType: "max", planTier: "max_20x")) == "Max 20×")
        #expect(ClaudeAccountText.plan(ClaudeAccount(planTier: "max_5x")) == "Max 5×")
        #expect(ClaudeAccountText.plan(ClaudeAccount(subscriptionType: "pro")) == "Pro")
        #expect(ClaudeAccountText.plan(ClaudeAccount(subscriptionType: "team_premium")) == "Team Premium")
        #expect(ClaudeAccountText.plan(ClaudeAccount()) == nil)
    }

    @Test func howCallsAreBilled() {
        #expect(
            ClaudeAccountText.billing(StandInClaudeAccountReader.madeUpAccount).contains(
                "through this Claude subscription"))
        #expect(
            ClaudeAccountText.billing(ClaudeAccount(authMethod: "console", apiProvider: "firstParty"))
                == "Claude calls are billed per token through the Anthropic API or Console.")
        #expect(ClaudeAccountText.billing(ClaudeAccount(apiProvider: "bedrock")).contains("Amazon Bedrock"))
    }

    @Test func whenTheLoginExpires() throws {
        let account = StandInClaudeAccountReader.madeUpAccount
        let utc = try #require(TimeZone(identifier: "UTC"))
        let before = Date(timeIntervalSince1970: 1_797_789_600)
        let after = Date(timeIntervalSince1970: 1_900_000_000)
        // Foundation may put a narrow no-break space before "PM", so the words are compared with plain spaces.
        let words = ClaudeAccountText.expiry(account, now: before, timeZone: utc)?
            .replacingOccurrences(of: "\u{202F}", with: " ")
        #expect(words == "The login expires Jan 19, 2027 at 6:00 PM.")
        #expect(ClaudeAccountText.expiry(account, now: after, timeZone: utc)?.hasPrefix("The login expired") == true)
        #expect(ClaudeAccountText.expiry(ClaudeAccount(), now: before) == nil)
    }

    @Test func withNoAccountItSaysHowToSignIn() {
        for status in [ClaudeAccountStatus.signedOut, .noCLI, .unreadable("it exited 2 without a status")] {
            #expect(ClaudeAccountText.unavailable(status)?.contains("`claude auth login` in Terminal") == true)
        }
        #expect(ClaudeAccountText.unavailable(.signedIn(ClaudeAccount())) == nil)
    }
}
