import Foundation
import Testing

@testable import AtelierStudio

@Suite("SecretRedactor")
struct SecretRedactorTests {
    static let secret = "tok_9f8e7d6c"

    @Test func redactsTheValueItsEncodingsAndNothingElse() {
        let redactor = SecretRedactor(secrets: [Self.secret])
        let plain = redactor.redact("GET https://feeds.example.com/p.csv?token=tok_9f8e7d6c failed")
        #expect(plain == "GET https://feeds.example.com/p.csv?token=[redacted] failed")
        let encoded = redactor.redact("?token=tok%5F9f8e7d6c&x=1")
        #expect(!encoded.contains("9f8e7d6c") && encoded.contains("token="), Comment(rawValue: encoded))
        let lower = redactor.redact("?token=tok%5f9f8e7d6c")
        #expect(!lower.contains("9f8e7d6c"), Comment(rawValue: lower))
        #expect(redactor.redact("the token is fine") == "the token is fine")
    }

    @Test func aBase64HeaderIsRedactedInEveryAlignment() {
        let redactor = SecretRedactor(secrets: [Self.secret])
        for prefix in ["", "a", "ab", "user:", "bearer "] {
            let encoded = Data((prefix + Self.secret + "tail").utf8).base64EncodedString()
            let text = "Authorization: Basic \(encoded)"
            #expect(redactor.contains(text), "\(prefix)")
            #expect(!redactor.redact(text).contains(String(encoded.dropFirst(8).prefix(8))), "\(prefix)")
        }
        let alone = Data(Self.secret.utf8).base64EncodedString()
        #expect(redactor.redact("x \(alone) y").contains("[redacted]"))
    }

    @Test func containsFindsEveryForm() {
        let redactor = SecretRedactor(secrets: [Self.secret])
        #expect(redactor.contains("a tok_9f8e7d6c b"))
        #expect(redactor.contains("tok%5F9f8e7d6c"))
        #expect(!redactor.contains("nothing to see"))
    }

    @Test func aShortSecretIsIgnoredNotRedacted() {
        let redactor = SecretRedactor(secrets: ["abc12", ""])
        #expect(redactor.redact("abc12 and abc12") == "abc12 and abc12")
        #expect(!redactor.contains("abc12"))
    }

    @Test func manySecretsAreAllRemoved() {
        let redactor = SecretRedactor(secrets: ["first-secret", "second-secret"])
        #expect(redactor.redact("a first-secret b second-secret c") == "a [redacted] b [redacted] c")
    }

    @Test func redactsWhatASubstitutionWritesIntoAnAddress() throws {
        // `a-b/c+d~e.f_g` is written `a-b%2Fc%2Bd~e.f_g` by the URL substitution, which the other encodings miss.
        let secret = "a-b/c+d~e.f_g"
        let secrets = InMemoryPluginSecrets()
        try secrets.save(secret, plugin: "example-feed", key: "feedToken")
        let settings = try ResolvedSettings.resolve(
            manifest: PluginSettingsTests.manifest, plain: [:], secrets: secrets)
        let url = settings.substitute(url: "https://feeds.example.com/x.csv?token={feedToken}")
        #expect(url.contains("a-b%2Fc%2Bd~e.f_g"))
        let redactor = SecretRedactor(secrets: [secret])
        #expect(redactor.contains(url))
        #expect(redactor.redact(url) == "https://feeds.example.com/x.csv?token=[redacted]")
    }
}

@Suite("SecretRedactor JSON forms")
struct SecretRedactorJSONTests {
    static let secret = #"ab"cd\ef/12é"#

    @Test func aSecretEchoedInsideJSONIsRedactedOnceOrTwiceEscaped() throws {
        let redactor = SecretRedactor(secrets: [Self.secret])
        let once = try String(
            decoding: JSONSerialization.data(withJSONObject: [Self.secret]), as: UTF8.self
        ).dropFirst(2).dropLast(2)
        let twice = try String(
            decoding: JSONSerialization.data(withJSONObject: [String(once)]), as: UTF8.self
        ).dropFirst(2).dropLast(2)
        for text in [String(once), String(twice), #"ab\"cd\\ef/12é"#, #"ab\"cd\\ef\/12é"#] {
            let redacted = redactor.redact("bad body {\"token\": \"\(text)\"}")
            #expect(redacted.contains("[redacted]") && !redacted.contains("cd"), "\(text) -> \(redacted)")
        }
        #expect(redactor.contains(String(once)))
    }

    @Test func bytesAreRedactedWhateverTheirEncoding() {
        let redactor = SecretRedactor(secrets: ["tok_9f8e7d6c"])
        var data = Data([0xFF, 0x00])
        data.append(Data("tok_9f8e7d6c".utf8))
        data.append(contentsOf: [0xE9, 0x20])
        data.append(Data("tok_9f8e7d6c".utf8))
        let redacted = redactor.redact(data)
        #expect(redacted.range(of: Data("tok_9f8e7d6c".utf8)) == nil)
        #expect(
            redacted == Data([0xFF, 0x00]) + Data("[redacted]".utf8) + Data([0xE9, 0x20]) + Data("[redacted]".utf8))
        #expect(redactor.redact(Data("nothing here".utf8)) == Data("nothing here".utf8))
    }
}
