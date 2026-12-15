import Foundation
import Testing

@testable import AtelierStudio

@Suite("URLGate")
struct URLGateTests {
    static let gate = URLGate(hosts: ["feeds.example.com", "img.example.com"])

    static func url(_ text: String) throws -> URL { try #require(URL(string: text), "\(text)") }

    static func fetching(_ text: String, gate: URLGate = gate) throws -> URLGate.Verdict {
        gate.verdict(forFetching: try url(text))
    }

    @Test func onlyDeclaredHostsOverHttpsAreFetched() throws {
        #expect(try Self.fetching("https://feeds.example.com/p.csv") == .allowed)
        #expect(try Self.fetching("https://img.example.com/a.jpg?w=1") == .allowed)
        #expect(try Self.fetching("https://FEEDS.Example.com./p.csv") == .allowed)
        for refused in [
            "http://feeds.example.com/p.csv", "https://evil.example.net/",
            "https://feeds.example.com.evil.example.net/",
            "https://xfeeds.example.com/", "https://example.com/", "ftp://feeds.example.com/p.csv",
            "https://feeds.example.com/p.csv#frag",
        ] {
            #expect(try Self.fetching(refused) != .allowed, "\(refused)")
        }
    }

    @Test func userinfoCannotSmuggleAHost() throws {
        for refused in [
            "https://feeds.example.com@evil.example.net/", "https://feeds.example.com:x@evil.example.net/",
            "https://user:pw@feeds.example.com/", "https://user@feeds.example.com/",
        ] {
            guard let url = URL(string: refused) else { continue }
            #expect(Self.gate.verdict(forFetching: url) != .allowed, "\(refused)")
        }
    }

    @Test func ipLiteralsAreRefusedInEveryNotation() throws {
        let named = URLGate(
            hosts: ["93.184.216.34", "2130706433", "0x7f.1", "017700000001", "2001:db8::1", "[2001:db8::1]"])
        for refused in [
            "https://93.184.216.34/", "https://[2001:db8::1]/", "https://2130706433/", "https://0x7f.1/",
            "https://017700000001/", "https://127.1/", "https://1.2.3.4.5/",
        ] {
            guard let url = URL(string: refused) else { continue }
            #expect(Self.gate.verdict(forFetching: url) != .allowed, "\(refused)")
            #expect(named.verdict(forFetching: url) != .allowed, "named: \(refused)")
        }
    }

    @Test func portsOtherThan443AreRefused() throws {
        #expect(try Self.fetching("https://feeds.example.com:443/p.csv") == .allowed)
        for refused in ["https://feeds.example.com:8443/p.csv", "https://feeds.example.com:80/p.csv"] {
            #expect(try Self.fetching(refused) != .allowed, "\(refused)")
        }
    }

    @Test func aReasonNamesNoQueryAndNoCredentials() throws {
        let url = try Self.url("https://user:hunter2secret@feeds.example.com/p.csv?token=tok_9f8e7d6c")
        guard case .refused(let why) = Self.gate.verdict(forFetching: url) else {
            Issue.record("allowed")
            return
        }
        #expect(!why.contains("hunter2secret") && !why.contains("tok_9f8e7d6c"), "\(why)")
        guard case .refused(let other) = try Self.fetching("https://evil.example.net/p.csv?token=tok_9f8e7d6c") else {
            Issue.record("allowed")
            return
        }
        #expect(other.contains("evil.example.net") && !other.contains("tok_9f8e7d6c"), "\(other)")
    }

    @Test func mediaFollowsTheFetchingRules() throws {
        #expect(Self.gate.verdict(forMedia: try Self.url("https://img.example.com/a.jpg")) == .allowed)
        #expect(Self.gate.verdict(forMedia: try Self.url("https://cdn.example.net/a.jpg")) != .allowed)
        #expect(Self.gate.verdict(forMedia: try Self.url("http://img.example.com/a.jpg")) != .allowed)
    }

    @Test func aLinkNeedsNoDeclaredHostButMustBePublicHttps() throws {
        #expect(URLGate.verdict(forLink: try Self.url("https://shop.example.com/p/1")) == .allowed)
        for refused in [
            "https://10.0.0.1/x", "http://shop.example.com/", "https://localhost/", "https://93.184.216.34/p",
            "https://user:pw@shop.example.com/p", "https://shop.local/p",
        ] {
            #expect(URLGate.verdict(forLink: try Self.url(refused)) != .allowed, "\(refused)")
        }
    }
}
