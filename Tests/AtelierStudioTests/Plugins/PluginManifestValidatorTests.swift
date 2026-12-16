import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("PluginManifestValidator")
struct PluginManifestValidatorTests {
    /// A clean made-up CSV manifest.
    static func manifest(_ edit: (inout PluginManifest) -> Void = { _ in }) -> PluginManifest {
        var manifest = PluginManifest(
            id: "example-furniture", name: "Example Furniture", version: "1.0.0", license: "MIT",
            terms: PluginTerms(
                termsVersion: "2026-12-01", mayStoreProducts: true, mayKeepPhotos: false, mayKeepModels: false,
                mayShowInApp: true, refreshDays: 7, removalDeadlineDays: 2, automatedAccess: .feed),
            network: PluginNetwork(
                hosts: ["feeds.example.com", "img.example.com"], requestsPerSecond: 1, maxBytes: 200_000_000,
                maxRecords: 50_000),
            settings: [PluginSetting(key: "feedToken", label: "Feed token", secret: true, required: true)],
            feed: PluginFeed(
                url: "https://feeds.example.com/products.csv?token={feedToken}", format: .csv, defaultUnit: .in,
                fields: [
                    "itemID": .column("id"), "name": .column("title"), "pageURL": .column("link"),
                    "photos": .spec(FieldSpec(columns: ["image_link", "extra_image_link"], split: ",")),
                    "offers.amount": .spec(FieldSpec(column: "price", pattern: "^([0-9.]+) [A-Z]{3}$", group: 1)),
                ]))
        edit(&manifest)
        return manifest
    }

    static func errors(_ manifest: PluginManifest, installed: Set<String> = []) -> [ManifestFinding] {
        PluginManifestValidator.validate(manifest, installedIDs: installed).filter { $0.severity == .error }
    }

    @Test func theExampleManifestIsClean() {
        #expect(PluginManifestValidator.validate(Self.manifest()) == [])
    }

    @Test func wordsForAPersonAreOneLineAndShort() {
        let longest = PluginManifestValidator.textLimits
        func paths(_ edit: (inout PluginManifest) -> Void) -> [String] {
            Self.errors(Self.manifest(edit)).map(\.path)
        }
        #expect(paths { $0.name = "Two\nLines" } == ["/name"])
        #expect(paths { $0.version = "1.0\u{7}" } == ["/version"])
        #expect(paths { $0.terms.attribution = "Products from\r\nExample" } == ["/terms/attribution"])
        #expect(paths { $0.terms.termsVersion = "2026\t12" } == ["/terms/termsVersion"])
        #expect(paths { $0.settings[0].label = "Feed\ntoken" } == ["/settings/0/label"])
        #expect(paths { $0.name = String(repeating: "n", count: longest.name + 1) } == ["/name"])
        #expect(
            paths { $0.terms.termsVersion = String(repeating: "v", count: longest.termsVersion + 1) } == [
                "/terms/termsVersion"
            ])
        #expect(
            paths { $0.terms.attribution = String(repeating: "a", count: longest.attribution + 1) } == [
                "/terms/attribution"
            ])
        #expect(paths { $0.terms.attribution = "  " } == ["/terms/attribution"])
        #expect(paths { $0.terms.attribution = String(repeating: "a", count: longest.attribution) } == [])
    }

    @Test func idsAreChecked() {
        for id in ["made-up", "Bad_ID", String(repeating: "a", count: 41), "example-furniture"] {
            let found = Self.errors(Self.manifest { $0.id = id }, installed: ["example-furniture"])
            #expect(found.contains { $0.path == "/id" }, "\(id): \(found)")
        }
    }

    @Test func tierTwoIsRefusedWithAWords() {
        let found = Self.errors(Self.manifest { $0.tier = 2 })
        #expect(found.contains { $0.path == "/tier" && $0.message.contains("later Drawing Room") })
    }

    @Test func hostsAreCheckedLikeAddresses() {
        for host in [
            "127.0.0.1", "2130706433", "0x7f.0.0.1", "[::1]", "10.0.0.5", "localhost", "*.example.com",
            "feeds.example.com:8443", "Feeds.Example.com", "a.local", "example",
        ] {
            let found = Self.errors(Self.manifest { $0.network.hosts = [host] })
            #expect(found.contains { $0.path == "/network/hosts/0" }, "\(host)")
        }
        let empty = Self.errors(Self.manifest { $0.network.hosts = [] })
        #expect(empty.contains { $0.path == "/network/hosts" })
        let clean = Self.errors(Self.manifest { $0.network.hosts = ["feeds.example.com", "img.example.com"] })
        #expect(clean.isEmpty, "\(clean)")
    }

    @Test func limitsAboveTheCeilingsAreRefused() {
        let edits: [(String, (inout PluginManifest) -> Void)] = [
            ("/network/requestsPerSecond", { $0.network.requestsPerSecond = 11 }),
            ("/network/maxBytes", { $0.network.maxBytes = 1_000_000_001 }),
            ("/network/timeoutSeconds", { $0.network.timeoutSeconds = 31 }),
            ("/network/maxRecords", { $0.network.maxRecords = 1_000_001 }),
            ("/network/maxRecords", { $0.network.maxRecords = 0 }),
        ]
        for (path, edit) in edits {
            #expect(Self.errors(Self.manifest(edit)).contains { $0.path == path }, "\(path)")
        }
        let none = PluginNetwork(hosts: ["feeds.example.com"])
        let limits = PluginManifestValidator.effectiveLimits(none)
        #expect(limits.requestsPerSecond == 1 && limits.maxBytes == 200_000_000)
        #expect(limits.maxRecords == 50_000 && limits.timeoutSeconds == 30)
        let high = PluginManifestValidator.effectiveLimits(
            PluginNetwork(hosts: ["feeds.example.com"], requestsPerSecond: 99, maxBytes: Int64.max, maxRecords: .max))
        #expect(high.requestsPerSecond == 10 && high.maxBytes == 1_000_000_000 && high.maxRecords == 1_000_000)
    }

    @Test func aSlotInTheHostIsRefused() {
        let host = Self.errors(Self.manifest { $0.feed?.url = "https://{feedHost}/x.csv" })
        #expect(host.contains { $0.path == "/feed/url" && $0.message.contains("host") })
        let port = Self.errors(Self.manifest { $0.feed?.url = "https://feeds.example.com:{port}/x" })
        #expect(port.contains { $0.path == "/feed/url" })
        let fine = Self.errors(Self.manifest { $0.feed?.url = "https://feeds.example.com/x.csv?token={feedToken}" })
        #expect(fine.isEmpty)
        let undeclared = Self.errors(
            Self.manifest {
                $0.settings = []
                $0.feed?.url = "https://feeds.example.com/x.csv?token={feedToken}"
            })
        #expect(undeclared.contains { $0.path == "/feed/url" && $0.message.contains("feedToken") })
        let header = Self.errors(Self.manifest { $0.feed?.headers = ["Authorization": "Bearer {nothing}"] })
        #expect(header.contains { $0.path == "/feed/headers/Authorization" })
    }

    @Test func theFeedUrlMustBeHttpsOnADeclaredHostWithNoCredentials() {
        for url in [
            "http://feeds.example.com/x.csv", "https://evil.example.net/x.csv",
            "https://feeds.example.com@evil.example.net/x.csv", "https://user:pw@feeds.example.com/x.csv",
            "https://feeds.example.com:8443/x.csv", "https://93.184.216.34/x.csv", "ftp://feeds.example.com/x",
            "feeds.example.com/x.csv",
        ] {
            let found = Self.errors(Self.manifest { $0.feed?.url = url })
            #expect(found.contains { $0.path == "/feed/url" }, "\(url)")
        }
    }

    @Test func aCatastrophicPatternIsRefused() {
        func errors(_ pattern: String, group: Int? = 1) -> [ManifestFinding] {
            Self.errors(
                Self.manifest {
                    $0.feed?.fields["offers.amount"] = .spec(FieldSpec(column: "price", pattern: pattern, group: group))
                })
        }
        for bad in [
            "^(a+)+$", "(.*)\\1", "(?=x)(a)", "(?<!x)(a)", "(a|aa)+(b)", "((a*)b)*",
            String(repeating: "a", count: 200) + "(b)",
        ] {
            #expect(!errors(bad).isEmpty, "\(bad)")
        }
        #expect(errors("^([0-9.]+) [A-Z]{3}$").isEmpty)
        #expect(!errors("^([0-9.]+) [A-Z]{3}$", group: 2).isEmpty)
        // One unbounded repeat is the most a pattern gets, however many bounded ones it has.
        #expect(errors("(?:[0-9]{1,3})x([0-9]+)", group: 1).isEmpty)
        for bad in [".*.*.*.*.*x", "[a-z]+\\d+", "a{2,}b*", "(?:[0-9]+)x([0-9]+)"] {
            let found = errors(bad, group: 0)
            #expect(found.contains { $0.message.contains("unbounded") }, "\(bad): \(found)")
        }
        #expect(!errors("[").isEmpty)
    }

    @Test func requiredMappingsAreRequired() {
        for target in PluginManifestValidator.requiredTargets {
            let found = Self.errors(Self.manifest { $0.feed?.fields[target] = nil })
            #expect(found.contains { $0.path == "/feed/fields/\(target)" }, "\(target)")
        }
        let unknown = Self.errors(Self.manifest { $0.feed?.fields["price"] = .column("price") })
        #expect(unknown.contains { $0.path == "/feed/fields/price" })
        let evidence = Self.errors(Self.manifest { $0.feed?.fields["evidence.material"] = .column("material") })
        #expect(evidence.isEmpty, "\(evidence)")
    }

    @Test func aFieldSpecNamesExactlyOneSource() {
        let none = Self.errors(Self.manifest { $0.feed?.fields["maker"] = .spec(FieldSpec(split: ",")) })
        #expect(none.contains { $0.path == "/feed/fields/maker" })
        let two = Self.errors(
            Self.manifest { $0.feed?.fields["maker"] = .spec(FieldSpec(column: "a", constant: "b")) })
        #expect(two.contains { $0.path == "/feed/fields/maker" })
        let unit = Self.errors(Self.manifest { $0.feed?.fields["maker"] = .spec(FieldSpec(column: "a", unit: .cm)) })
        #expect(unit.contains { $0.path == "/feed/fields/maker" })
        let width = Self.errors(
            Self.manifest { $0.feed?.fields["dimensions.width"] = .spec(FieldSpec(column: "w", unit: .cm)) })
        #expect(width.isEmpty)
    }

    @Test func aFeedThatNoOneMayFetchIsAnError() {
        let found = Self.errors(Self.manifest { $0.terms.automatedAccess = .none })
        #expect(found.contains { $0.path == "/terms/automatedAccess" })
    }

    @Test func xmlAndJsonAreNotSupportedYet() {
        for format in [PluginFeed.Format.xml, .json] {
            let found = Self.errors(Self.manifest { $0.feed?.format = format })
            #expect(found.contains { $0.path == "/feed/format" && $0.message.contains("not supported") })
        }
        let clean = Self.errors(Self.manifest { $0.feed?.format = .tsv })
        #expect(clean.isEmpty, "\(clean)")
    }

    @Test func settingsKeysAreUniqueAndSimple() {
        let found = Self.errors(
            Self.manifest {
                $0.settings = [
                    PluginSetting(key: "feedToken", label: "A"), PluginSetting(key: "feedToken", label: "B"),
                    PluginSetting(key: "9bad", label: "C"),
                ]
            })
        #expect(found.contains { $0.path == "/settings/1/key" })
        #expect(found.contains { $0.path == "/settings/2/key" })
    }

    @Test func aFeedIsRequiredAndLicenseAndTermsAreChecked() {
        let noFeed = Self.errors(Self.manifest { $0.feed = nil })
        #expect(noFeed.contains { $0.path == "/feed" })
        let noLicense = Self.errors(Self.manifest { $0.license = "" })
        #expect(noLicense.contains { $0.path == "/license" })
        let longLicense = Self.errors(Self.manifest { $0.license = String(repeating: "A", count: 65) })
        #expect(longLicense.contains { $0.path == "/license" })
        let noVersion = Self.errors(Self.manifest { $0.terms.termsVersion = " " })
        #expect(noVersion.contains { $0.path == "/terms/termsVersion" })
        let noDays = Self.errors(Self.manifest { $0.terms.refreshDays = 0 })
        #expect(noDays.contains { $0.path == "/terms/refreshDays" })
    }
}
