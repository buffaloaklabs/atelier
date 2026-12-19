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

    @Test func aTierTwoManifestNeedsAProgramAndNoFeed() {
        let found = Self.errors(Self.manifest { $0.tier = 2 })
        #expect(found.contains { $0.path == "/program" && $0.message.contains("required") })
        #expect(found.contains { $0.path == "/feed" })
        #expect(Self.errors(Self.manifest { $0.tier = 3 }).contains { $0.path == "/tier" })
        let stray = Self.errors(Self.manifest { $0.program = PluginProgram(executable: "bin/plugin") })
        #expect(stray.contains { $0.path == "/program" })
    }

    static func program(_ edit: (inout PluginProgram) -> Void = { _ in }) -> PluginManifest {
        var program = PluginProgram(
            executable: "bin/plugin", interpreter: "/bin/sh", feeds: ["https://feeds.example.com/v1/items"])
        edit(&program)
        return Self.manifest {
            $0.tier = 2
            $0.feed = nil
            $0.settings = [PluginSetting(key: "storeID", label: "Store")]
            $0.program = program
        }
    }

    @Test func aCleanProgramManifestHasNoFinding() {
        #expect(PluginManifestValidator.validate(Self.program()) == [])
        #expect(PluginManifestValidator.validate(Self.program { $0.interpreter = nil }) == [])
    }

    @Test func theProgramsPathsAreChecked() {
        for executable in ["", "/bin/sh", "../x", "bin//x", "bin/./x", "a/../b", "plugin.json"] {
            let found = Self.errors(Self.program { $0.executable = executable })
            #expect(found.contains { $0.path == "/program/executable" }, "\(executable): \(found)")
        }
        for interpreter in [
            "sh", "/bin/../bin/sh", "/bin//sh", "/bin/", "/", "/bin/./sh", "/usr/bin/python3", "/usr/bin/git",
        ] {
            let found = Self.errors(Self.program { $0.interpreter = interpreter })
            #expect(found.contains { $0.path == "/program/interpreter" }, "\(interpreter): \(found)")
        }
        for allowed in [
            "/opt/homebrew/Cellar/python@3.12/3.12.1/bin/python3.12", "/opt/homebrew/bin/python3.12",
            "/opt/homebrew/opt/python@3.12/bin/python3.12", "/usr/local/Cellar/node/22.1.0/bin/node",
            "/usr/local/bin/node", "/usr/bin/ruby",
        ] {
            #expect(Self.errors(Self.program { $0.interpreter = allowed }).isEmpty, "\(allowed)")
        }
        let home = "/" + "Users/someone"
        for refused in [
            "\(home)/bin/python3", "\(home)/.cargo/bin/deno", "/opt/tools/py", "/private/var/x/bin/y", "/tmp/sh",
        ] {
            #expect(
                Self.errors(Self.program { $0.interpreter = refused }).contains { $0.path == "/program/interpreter" },
                "\(refused)")
        }
    }

    @Test func aProgramsRunTimeIsUnderTheCeiling() {
        for seconds in [0, -5, 3601] {
            #expect(
                Self.errors(Self.program { $0.maxRunSeconds = seconds }).contains {
                    $0.path == "/program/maxRunSeconds"
                })
        }
        #expect(Self.errors(Self.program { $0.maxRunSeconds = 3600 }).isEmpty)
    }

    @Test func aProgramStillNeedsHostsAndAllowedAccess() {
        var manifest = Self.program()
        manifest.terms.automatedAccess = .none
        manifest.network.hosts = []
        let found = Self.errors(manifest)
        #expect(
            found.contains { $0.path == "/terms/automatedAccess" } && found.contains { $0.path == "/network/hosts" })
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

    /// `join` (decision 1009): on `itemID` alone, over two or more columns, 1 to 4 characters, no whitespace.
    @Test func aJoinIsCheckedWhereverItIs() {
        func messages(_ field: String, _ spec: FieldSpec) -> [String] {
            Self.errors(Self.manifest { $0.feed?.fields[field] = .spec(spec) })
                .filter { $0.path == "/feed/fields/\(field)" }.map(\.message)
        }
        #expect(messages("itemID", FieldSpec(columns: ["adId", "id"], join: ":")) == [])
        #expect(messages("itemID", FieldSpec(columns: ["network", "adId", "id"], join: "--")) == [])
        #expect(messages("maker", FieldSpec(columns: ["a", "b"], join: ":")) == ["join applies to itemID only"])
        #expect(messages("photos", FieldSpec(columns: ["a", "b"], join: ":")) == ["join applies to itemID only"])
        let length = "join must be 1 to 4 characters with no whitespace or control character"
        for text in ["", "abcde", " ", "a b", "\t", ":\u{7}"] {
            #expect(messages("itemID", FieldSpec(columns: ["adId", "id"], join: text)) == [length], "\(text)")
        }
        #expect(messages("itemID", FieldSpec(columns: ["id"], join: ":")) == ["join needs columns naming two or more"])
        #expect(
            messages("itemID", FieldSpec(column: "id", join: ":")) == ["join needs columns naming two or more"])
        #expect(
            messages("itemID", FieldSpec(columns: ["adId", "id"]))
                == ["columns apply to photos only, or to itemID with a join"])
        let json = Self.errors(
            Self.manifest {
                $0.feed?.format = .json
                $0.feed?.rowPath = "items[*]"
                $0.feed?.fields["photos"] = nil
                $0.feed?.fields["itemID"] = .spec(FieldSpec(columns: ["ad.id", "id[0"], join: ":"))
            })
        #expect(json.contains { $0.path == "/feed/fields/itemID" && $0.message.contains("path") }, "\(json)")
    }

    /// `template` (decision 1100): on an address field alone, `https://` and a literal host first, braces balanced,
    /// within its caps, and one source of four.
    @Test func aTemplateIsCheckedWhereverItIs() {
        func messages(_ field: String, _ spec: FieldSpec) -> [String] {
            Self.errors(Self.manifest { $0.feed?.fields[field] = .spec(spec) })
                .filter { $0.path == "/feed/fields/\(field)" }.map(\.message)
        }
        let good = "https://shop.example.com/products/{handle}"
        for field in ["pageURL", "affiliateURL", "photos"] {
            #expect(messages(field, FieldSpec(template: good)) == [], "\(field)")
        }
        #expect(messages("pageURL", FieldSpec(template: "https://shop.example.com/{{p}}/{a}-{b}?x={c}")) == [])
        #expect(
            messages("pageURL", FieldSpec(template: good, pattern: "^(https://.+)$", group: 1)) == [])
        #expect(
            messages("maker", FieldSpec(template: good))
                == ["template applies to pageURL, affiliateURL and photos only"])
        let start = "template must start with https:// and a host named by name, then /, before any placeholder"
        for text in [
            "http://shop.example.com/{handle}", "https://{host}/p", "https://shop.example.com{path}",
            "https://user@shop.example.com/{h}", "https://shop.example.com:8443/{h}", "https://127.0.0.1/{h}",
            "HTTPS://shop.example.com/{h}", "{base}/products", "https:///{h}",
        ] {
            #expect(messages("pageURL", FieldSpec(template: text)) == [start], "\(text)")
        }
        #expect(
            messages("pageURL", FieldSpec(template: "https://shop.example.com/{handle"))
                == ["template has a brace with no partner; write {{ or }} for a literal brace"])
        #expect(
            messages("pageURL", FieldSpec(template: "https://shop.example.com/}"))
                == ["template has a brace with no partner; write {{ or }} for a literal brace"])
        #expect(
            messages("pageURL", FieldSpec(template: "https://shop.example.com/{}"))
                == ["template has a placeholder that names no path"])
        #expect(
            messages("pageURL", FieldSpec(template: "https://shop.example.com/sale"))
                == ["template has no placeholder; use constant for fixed text"])
        let many =
            "https://shop.example.com/"
            + (0...FieldSpec.maximumTemplatePlaceholders).map { "{p\($0)}" }
            .joined(separator: "/")
        #expect(messages("pageURL", FieldSpec(template: many)) == ["template has more than 8 placeholders"])
        let long = "https://shop.example.com/{h}/" + String(repeating: "a", count: FieldSpec.maximumTemplateLength)
        #expect(messages("pageURL", FieldSpec(template: long)) == ["template is longer than 500 characters"])
        #expect(
            messages("pageURL", FieldSpec(column: "link", template: good))
                == ["must name exactly one of column, columns, constant or template"])
        let json = Self.errors(
            Self.manifest {
                $0.feed?.format = .json
                $0.feed?.rowPath = "items[*]"
                $0.feed?.fields["photos"] = nil
                $0.feed?.fields["pageURL"] = .spec(FieldSpec(template: "https://shop.example.com/p/{id[0}"))
            })
        #expect(json.contains { $0.path == "/feed/fields/pageURL" && $0.message.contains("path") }, "\(json)")
    }

    @Test func aFeedThatNoOneMayFetchIsAnError() {
        let found = Self.errors(Self.manifest { $0.terms.automatedAccess = .none })
        #expect(found.contains { $0.path == "/terms/automatedAccess" })
    }

    @Test func xmlAndJsonNeedARowPath() {
        for format in [PluginFeed.Format.xml, .json] {
            let found = Self.errors(Self.manifest { $0.feed?.format = format })
            #expect(found.contains { $0.path == "/feed/rowPath" && $0.message.contains("required") })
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

@Suite("PluginManifestValidator documents, pagination and pages")
struct PluginManifestDocumentValidatorTests {
    static func json(_ edit: (inout PluginManifest) -> Void = { _ in }) -> PluginManifest {
        PluginManifestValidatorTests.manifest {
            $0.network.maxRecords = 1_000
            $0.feed?.format = .json
            $0.feed?.rowPath = "data.items[*]"
            $0.feed?.url = "https://feeds.example.com/items?token={feedToken}"
            $0.feed?.fields = [
                "itemID": .column("id"), "name": .column("title"), "pageURL": .column("link"),
                "photos": .spec(FieldSpec(column: "images[*].url")),
            ]
            edit(&$0)
        }
    }

    static func paths(_ manifest: PluginManifest) -> [String] {
        PluginManifestValidatorTests.errors(manifest).map(\.path)
    }

    @Test func aCleanJSONAndXMLManifestHasNoErrors() {
        #expect(Self.paths(Self.json()) == [])
        let xml = Self.json {
            $0.feed?.format = .xml
            $0.feed?.rowPath = "catalog.product"
            $0.feed?.fields["itemID"] = .column("@id")
        }
        #expect(Self.paths(xml) == [])
    }

    @Test func rowPathAndPathsAreChecked() {
        #expect(Self.paths(Self.json { $0.feed?.rowPath = nil }) == ["/feed/rowPath"])
        #expect(Self.paths(Self.json { $0.feed?.rowPath = "a..b" }) == ["/feed/rowPath"])
        #expect(Self.paths(Self.json { $0.feed?.fields["name"] = .column("a b") }) == ["/feed/fields/name"])
        #expect(Self.paths(Self.json { $0.feed?.fields["name"] = .column("@id") }) == ["/feed/fields/name"])
        let csv = PluginManifestValidatorTests.manifest { $0.feed?.rowPath = "a" }
        #expect(PluginManifestValidatorTests.errors(csv).map(\.path) == ["/feed/rowPath"])
        #expect(Self.paths(Self.json { $0.feed?.delimiter = "," }) == ["/feed/delimiter"])
    }

    @Test func postNeedsABodyAndABodyNeedsPost() {
        let post = Self.json {
            $0.feed?.method = .post
            $0.feed?.body = .object(["query": .string("{ items { id } }"), "token": .string("{feedToken}")])
        }
        #expect(Self.paths(post) == [])
        #expect(Self.paths(Self.json { $0.feed?.method = .post }) == ["/feed/body"])
        #expect(Self.paths(Self.json { $0.feed?.body = .object([:]) }) == ["/feed/body"])
        #expect(
            Self.paths(
                Self.json {
                    $0.feed?.method = .post
                    $0.feed?.body = .string("x")
                }) == ["/feed/body"])
        let big = Self.json {
            $0.feed?.method = .post
            $0.feed?.body = .object(["q": .string(String(repeating: "x", count: 70_000))])
        }
        #expect(Self.paths(big) == ["/feed/body"])
    }

    @Test func aBodySlotCountsAsUsingItsSetting() {
        let post = Self.json {
            $0.feed?.url = "https://feeds.example.com/items"
            $0.feed?.method = .post
            $0.feed?.body = .object(["token": .string("{feedToken}")])
        }
        let findings = PluginManifestValidator.validate(post)
        #expect(!findings.contains { $0.message.contains("declared but no URL or header uses it") })
        let unused = Self.json { $0.feed?.url = "https://feeds.example.com/items" }
        #expect(
            PluginManifestValidator.validate(unused).contains { $0.message.contains("declared but no URL or header") })
    }

    @Test func paginationRulesPerKind() {
        func manifest(_ pagination: PluginPagination, post: Bool = false) -> PluginManifest {
            Self.json {
                $0.feed?.pagination = pagination
                if post {
                    $0.feed?.method = .post
                    $0.feed?.body = .object(["variables": .object([:])])
                }
            }
        }
        #expect(Self.paths(manifest(.init(type: .linkHeader, maxPages: 5))) == [])
        #expect(Self.paths(manifest(.init(type: .nextURLPath, maxPages: 5, path: "links.next"))) == [])
        #expect(Self.paths(manifest(.init(type: .offset, maxPages: 5, param: "offset", size: 100))) == [])
        #expect(Self.paths(manifest(.init(type: .page, maxPages: 5, param: "page", start: 1))) == [])
        let body = PluginPagination(
            type: .offset, maxPages: 5, param: "variables.offset", sizeParam: "variables.limit", size: 100, in: .body,
            totalPath: "data.total")
        #expect(Self.paths(manifest(body, post: true)) == [])
        let token = PluginPagination(
            type: .token, maxPages: 5, param: "variables.token", in: .body, tokenPath: "data.next")
        #expect(Self.paths(manifest(token, post: true)) == [])
        for bad in [
            PluginPagination(type: .linkHeader, maxPages: 0),
            PluginPagination(type: .linkHeader, maxPages: 5_000),
            PluginPagination(type: .nextURLPath, maxPages: 5),
            PluginPagination(type: .offset, maxPages: 5),
            PluginPagination(type: .offset, maxPages: 5, param: "bad name"),
            PluginPagination(type: .offset, maxPages: 5, param: "offset", size: 0),
            PluginPagination(type: .offset, maxPages: 5, param: "offset", sizeParam: "limit"),
            PluginPagination(type: .page, maxPages: 5, param: "page", totalPath: "t"),
            PluginPagination(type: .offset, maxPages: 5, param: "offset", start: 1),
            PluginPagination(type: .token, maxPages: 5, param: "t"),
            PluginPagination(type: .linkHeader, maxPages: 5, param: "x"),
        ] {
            #expect(!Self.paths(manifest(bad)).isEmpty, "\(bad)")
        }
        #expect(Self.paths(manifest(body)).contains("/feed/pagination/in"))
    }

    @Test func paginationNeedsMaxRecordsWritten() {
        let found = Self.paths(
            Self.json {
                $0.network.maxRecords = nil
                $0.feed?.pagination = .init(type: .linkHeader, maxPages: 2)
            })
        #expect(found == ["/network/maxRecords"])
    }

    @Test func pagesNeedACrawlsTerms() {
        func pages(_ from: PluginPages.Source, access: CatalogTerms.AutomatedAccess = .allowed) -> PluginManifest {
            Self.json {
                $0.terms.automatedAccess = access
                $0.feed?.pages = PluginPages(from: from, maxPages: 50)
                if from == .sitemap {
                    $0.feed?.format = .xml
                    $0.feed?.rowPath = nil
                    $0.feed?.fields = [:]
                } else {
                    $0.feed?.fields = ["pageURL": .column("link")]
                }
            }
        }
        #expect(Self.paths(pages(.sitemap)) == [])
        #expect(Self.paths(pages(.feed)) == [])
        #expect(Self.paths(pages(.sitemap, access: .feed)) == ["/terms/automatedAccess"])
        #expect(Self.paths(pages(.feed, access: .feed)) == ["/terms/automatedAccess"])
        let json = Self.json {
            $0.terms.automatedAccess = .allowed
            $0.feed?.pages = PluginPages(from: .sitemap, maxPages: 50)
            $0.feed?.fields = [:]
        }
        #expect(Self.paths(json).contains("/feed/format"))
        let noLink = Self.json {
            $0.terms.automatedAccess = .allowed
            $0.feed?.pages = PluginPages(from: .feed, maxPages: 50)
            $0.feed?.fields = [:]
        }
        #expect(Self.paths(noLink) == ["/feed/fields/pageURL"])
        let tooMany = pages(.feed)
        var many = tooMany
        many.feed?.pages?.maxPages = 5_000
        #expect(Self.paths(many) == ["/feed/pages/maxPages"])
        var combined = tooMany
        combined.feed?.pagination = .init(type: .linkHeader, maxPages: 2)
        #expect(Self.paths(combined) == ["/feed/pagination"])
        var deleted = tooMany
        deleted.feed?.fields["deleted"] = .column("gone")
        #expect(Self.paths(deleted) == ["/feed/fields/deleted"])
    }

    @Test func aDeletedMappingIsATarget() {
        #expect(Self.paths(Self.json { $0.feed?.fields["deleted"] = .column("isDeleted") }) == [])
    }

    @Suite("PluginManifestValidator review fixes")
    struct PluginManifestReviewValidatorTests {
        @Test func aSlotBesideAQuerysOwnBracesIsWarnedOfAndOneInAStringIsNot() {
            func findings(_ query: String) -> [ManifestFinding] {
                PluginManifestValidator.validate(
                    PluginManifestDocumentValidatorTests.json {
                        $0.settings.append(PluginSetting(key: "id", label: "Id"))
                        $0.feed?.url = "https://feeds.example.com/items?token={feedToken}"
                        $0.feed?.method = .post
                        $0.feed?.body = .object(["query": .string(query)])
                    })
            }
            let collision = findings("query { items {id} }")
            #expect(collision.contains { $0.severity == .warning && $0.path == "/feed/body" })
            #expect(!findings(#"query { items(pid: "{id}") { id } }"#).contains { $0.path == "/feed/body" })
            #expect(!findings("query { items { id } }").contains { $0.path == "/feed/body" })
        }

        @Test func theDocumentLimitIsCheckedAndNeverAboveACeiling() {
            let tooBig = PluginManifestDocumentValidatorTests.json { $0.network.maxDocumentBytes = 100_000_000 }
            #expect(PluginManifestDocumentValidatorTests.paths(tooBig) == ["/network/maxDocumentBytes"])
            let zero = PluginManifestDocumentValidatorTests.json { $0.network.maxDocumentBytes = 0 }
            #expect(PluginManifestDocumentValidatorTests.paths(zero) == ["/network/maxDocumentBytes"])
            #expect(PluginManifestValidator.documentLimit(PluginNetwork(hosts: ["a.example.com"])) == 64 * 1024 * 1024)
            #expect(
                PluginManifestValidator.documentLimit(PluginNetwork(hosts: ["a.example.com"], maxDocumentBytes: 5_000))
                    == 5_000)
            #expect(
                PluginManifestValidator.documentLimit(PluginNetwork(hosts: ["a.example.com"], maxBytes: 1_000_000))
                    == 1_000_000)
        }
    }
}
