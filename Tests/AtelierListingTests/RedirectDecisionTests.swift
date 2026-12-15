#if os(macOS)
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierListing

    /// The redirect rule alone, over made-up addresses: no session, no network (decision 916).
    @Suite("RedirectDecision")
    struct RedirectDecisionTests {
        static func url(_ text: String) -> URL { URL(string: text)! }

        @Test func reportModeStopsAtEveryRedirect() {
            let original = Self.url("https://feeds.example.com/a")
            for target in ["https://img.example.com/b", "https://feeds.example.com/c", "https://10.0.0.1/x"] {
                #expect(
                    RedirectDecision.decide(mode: .report, target: Self.url(target), original: original)
                        == .stop(refused: false))
            }
        }

        @Test func followPublicRefusesAPrivateTarget() {
            let original = Self.url("https://feeds.example.com/a")
            for target in [
                "https://10.0.0.1/x", "https://localhost/x", "https://printer.local/x", "ftp://feeds.example.com/",
            ] {
                #expect(
                    RedirectDecision.decide(mode: .followPublic, target: Self.url(target), original: original)
                        == .stop(refused: true), "\(target)")
            }
        }

        @Test func authorizationIsDroppedAcrossHosts() {
            let original = Self.url("https://feeds.example.com/a")
            #expect(
                RedirectDecision.decide(
                    mode: .followPublic, target: Self.url("https://img.example.com/b"), original: original)
                    == .followDroppingAuthorization)
            #expect(
                RedirectDecision.decide(
                    mode: .followPublic, target: Self.url("https://FEEDS.example.com/b"), original: original) == .follow
            )
        }
    }
#endif
