import Foundation
import Testing

@testable import AtelierCore

@Suite("PluginManifest")
struct PluginManifestTests {
    /// A made-up CSV plugin as the spec shows one, without the combined dimensions mapping.
    static let example = """
        {
          "manifestVersion": 1, "id": "example-furniture", "name": "Example Furniture",
          "version": "1.0.0", "license": "MIT", "tier": 1,
          "terms": { "termsVersion": "2026-12-01", "mayStoreProducts": true, "mayKeepPhotos": false,
                     "mayKeepModels": false, "mayShowInApp": true, "refreshDays": 7, "removalDeadlineDays": 2,
                     "automatedAccess": "feed", "attribution": "Products from Example Furniture" },
          "network": { "hosts": ["feeds.example.com", "img.example.com"], "requestsPerSecond": 1,
                       "maxBytes": 200000000, "maxRecords": 50000 },
          "settings": [{ "key": "feedToken", "label": "Feed token", "secret": true, "required": true }],
          "feed": {
            "url": "https://feeds.example.com/products.csv?token={feedToken}",
            "format": "csv", "delimiter": ",", "defaultUnit": "in",
            "fields": {
              "itemID": "id", "name": "title", "maker": "brand", "pageURL": "link",
              "identifiers.gtin": "gtin", "category": "product_type",
              "photos": { "columns": ["image_link", "additional_image_link"], "split": "," },
              "offers.amount": { "column": "price", "pattern": "^([0-9.]+) [A-Z]{3}$", "group": 1 }
            }
          }
        }
        """

    static func object(_ edit: (inout [String: Any]) -> Void = { _ in }) throws -> Data {
        var object = try JSONSerialization.jsonObject(with: Data(example.utf8)) as! [String: Any]
        edit(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    @Test func theSpecsExampleManifestReads() throws {
        let manifest = try PluginManifest.read(Data(Self.example.utf8))
        #expect(manifest.id == "example-furniture")
        #expect(manifest.tier == 1)
        #expect(
            manifest.settings == [PluginSetting(key: "feedToken", label: "Feed token", secret: true, required: true)])
        let feed = try #require(manifest.feed)
        #expect(feed.fields["name"] == .column("title"))
        #expect(
            feed.fields["photos"]
                == .spec(FieldSpec(columns: ["image_link", "additional_image_link"], split: ",")))
        #expect(feed.headers.isEmpty)
        #expect(manifest.terms.catalogTerms.refreshDays == 7)
    }

    @Test func aStringAndAnObjectAreBothFieldMappings() throws {
        let decoder = JSONDecoder()
        #expect(try decoder.decode(FieldMapping.self, from: Data(#""title""#.utf8)) == .column("title"))
        #expect(
            try decoder.decode(FieldMapping.self, from: Data(#"{"column":"price","pattern":"x","group":1}"#.utf8))
                == .spec(FieldSpec(column: "price", pattern: "x", group: 1)))
        let manifest = try PluginManifest.read(Data(Self.example.utf8))
        let again = try PluginManifest.read(try ContractCoding.encoder.encode(manifest))
        #expect(again == manifest)
    }

    @Test func absentSettingsHeadersAndFieldsDefaultToEmpty() throws {
        let data = try Self.object {
            $0["settings"] = nil
            var feed = $0["feed"] as! [String: Any]
            feed["fields"] = nil
            $0["feed"] = feed
        }
        let manifest = try PluginManifest.read(data)
        #expect(manifest.settings.isEmpty)
        #expect(manifest.feed?.fields.isEmpty == true)
        let tierTwo = try PluginManifest.read(try Self.object { $0["feed"] = nil })
        #expect(tierTwo.feed == nil)
    }

    @Test func unknownKeysAreRefusedAtEveryLevel() throws {
        func paths(_ edit: (inout [String: Any]) -> Void) throws -> [String] {
            let data = try Self.object(edit)
            do {
                _ = try PluginManifest.read(data)
                return []
            } catch {
                return error.issues.map(\.path)
            }
        }
        #expect(try paths { $0["extraKey"] = 1 } == ["/extraKey"])
        #expect(
            try paths {
                var terms = $0["terms"] as! [String: Any]
                terms["extraKey"] = 1
                $0["terms"] = terms
            } == ["/terms/extraKey"])
        #expect(
            try paths {
                var network = $0["network"] as! [String: Any]
                network["extraKey"] = 1
                $0["network"] = network
            } == ["/network/extraKey"])
        #expect(
            try paths {
                var feed = $0["feed"] as! [String: Any]
                feed["extraKey"] = 1
                $0["feed"] = feed
            } == ["/feed/extraKey"])
        #expect(
            try paths {
                var feed = $0["feed"] as! [String: Any]
                var fields = feed["fields"] as! [String: Any]
                fields["photos"] = ["column": "a", "extraKey": 1]
                feed["fields"] = fields
                $0["feed"] = feed
            } == ["/feed/fields/photos/extraKey"])
        #expect(
            try paths {
                $0["settings"] = [["key": "a", "label": "A", "extraKey": 1]]
            } == ["/settings/0/extraKey"])
    }

    /// `join` (decision 1009) reads on `itemID` and is refused, at its path, on any other field.
    @Test func aJoinReadsOnItemIDAloneAndTheSchemaAgrees() throws {
        func withMapping(_ field: String, _ mapping: [String: Any]) throws -> Data {
            try Self.object {
                var feed = $0["feed"] as! [String: Any]
                var fields = feed["fields"] as! [String: Any]
                fields[field] = mapping
                feed["fields"] = fields
                $0["feed"] = feed
            }
        }
        let joined = try withMapping("itemID", ["columns": ["adId", "id"], "join": ":"])
        let manifest = try PluginManifest.read(joined)
        #expect(manifest.feed?.fields["itemID"] == .spec(FieldSpec(columns: ["adId", "id"], join: ":")))
        #expect(try PluginManifest.read(try ContractCoding.encoder.encode(manifest)) == manifest)
        // The manifest's schema leaves a mapping's shape open; `FieldSpec`'s own schema holds the join's text.
        func specIssues(_ join: String) throws -> [ValidationIssue] {
            let data = try JSONSerialization.data(withJSONObject: ["columns": ["adId", "id"], "join": join])
            return JSONSchemaValidator.validate(
                data, against: FieldSpec.jsonSchema, definitions: ContractSchemas.definitions)
        }
        #expect(try specIssues(":").isEmpty && specIssues("--").isEmpty)
        for text in ["", "a b", "12345", "\t"] {
            #expect(try !specIssues(text).isEmpty, "\(text)")
        }
        let elsewhere = try withMapping("name", ["columns": ["brand", "title"], "join": " "])
        do {
            _ = try PluginManifest.read(elsewhere)
            Issue.record("a join on name read")
        } catch {
            #expect(
                error.issues == [ValidationIssue(path: "/feed/fields/name/join", problem: "applies to itemID only")])
        }
    }

    /// `template` (decision 1100) reads on `pageURL`, `affiliateURL` and `photos`, and is refused, at its path, on any
    /// other field; `FieldSpec`'s schema holds its start.
    @Test func aTemplateReadsOnAddressFieldsAloneAndTheSchemaAgrees() throws {
        func withMapping(_ field: String, _ mapping: [String: Any]) throws -> Data {
            try Self.object {
                var feed = $0["feed"] as! [String: Any]
                var fields = feed["fields"] as! [String: Any]
                fields[field] = mapping
                feed["fields"] = fields
                $0["feed"] = feed
            }
        }
        let address = "https://shop.example.com/products/{handle}"
        for field in ["pageURL", "affiliateURL", "photos"] {
            let manifest = try PluginManifest.read(try withMapping(field, ["template": address]))
            #expect(manifest.feed?.fields[field] == .spec(FieldSpec(template: address)))
            #expect(try PluginManifest.read(try ContractCoding.encoder.encode(manifest)) == manifest)
        }
        func specIssues(_ template: String) throws -> [ValidationIssue] {
            let data = try JSONSerialization.data(withJSONObject: ["template": template])
            return JSONSchemaValidator.validate(
                data, against: FieldSpec.jsonSchema, definitions: ContractSchemas.definitions)
        }
        #expect(try specIssues(address).isEmpty)
        for text in ["http://shop.example.com/{handle}", "https://{host}/p", "https://shop.example.com{path}"] {
            #expect(try !specIssues(text).isEmpty, "\(text)")
        }
        let elsewhere = try withMapping("name", ["template": address])
        do {
            _ = try PluginManifest.read(elsewhere)
            Issue.record("a template on name read")
        } catch {
            #expect(
                error.issues == [
                    ValidationIssue(
                        path: "/feed/fields/name/template", problem: "applies to pageURL, affiliateURL and photos only")
                ])
        }
    }

    @Test func aWrongTypeNamesItsPath() throws {
        let data = try Self.object { $0["tier"] = "1" }
        #expect(throws: PluginManifestError.self) { try PluginManifest.read(data) }
        do {
            _ = try PluginManifest.read(data)
        } catch {
            #expect(error.issues.map(\.path) == ["/tier"])
        }
    }

    @Test func aNewerManifestVersionIsRefused() throws {
        let newer = try Self.object { $0["manifestVersion"] = 2 }
        do {
            _ = try PluginManifest.read(newer)
            Issue.record("read a version 2 manifest")
        } catch {
            #expect(error.issues.map(\.path) == ["/manifestVersion"])
        }
        let huge = Data(repeating: 0x20, count: PluginManifest.maximumSize + 1)
        #expect(throws: PluginManifestError.self) { try PluginManifest.read(huge) }
        #expect(throws: PluginManifestError.self) { try PluginManifest.read(Data("[1]".utf8)) }
    }

    @Test func theSchemaAcceptsTheExampleAndRejectsABadOne() throws {
        func issues(_ data: Data) -> [ValidationIssue] {
            JSONSchemaValidator.validate(
                data, against: PluginManifest.jsonSchema, definitions: ContractSchemas.definitions)
        }
        #expect(issues(Data(Self.example.utf8)).isEmpty, "\(issues(Data(Self.example.utf8)))")
        #expect(issues(try Self.object { $0["tier"] = "1" }).contains { $0.path == "/tier" })
        #expect(!issues(try Self.object { $0["extraKey"] = 1 }).isEmpty)
    }

    @Test func theSchemaIsListedAmongTheWrittenSchemas() {
        #expect(ContractSchemas.all.contains { $0.name == "PluginManifest" })
        #expect(ContractSchemas.files().contains { $0.name == "PluginManifest.schema.json" })
    }

    @Test func paginationAndPagesReadAndRoundTrip() throws {
        let data = try Self.object {
            var feed = $0["feed"] as! [String: Any]
            feed["format"] = "json"
            feed["rowPath"] = "data.items"
            feed["pagination"] = ["type": "next-url-path", "maxPages": 5, "path": "links.next"]
            feed["pages"] = ["from": "sitemap", "extract": "jsonld", "maxPages": 20]
            $0["feed"] = feed
        }
        let manifest = try PluginManifest.read(data)
        let feed = try #require(manifest.feed)
        #expect(feed.rowPath == "data.items")
        #expect(feed.pagination == PluginPagination(type: .nextURLPath, maxPages: 5, path: "links.next"))
        #expect(feed.pages == PluginPages(from: .sitemap, extract: .jsonld, maxPages: 20))
        #expect(try PluginManifest.read(try ContractCoding.encoder.encode(manifest)) == manifest)
        let issues = JSONSchemaValidator.validate(
            data, against: PluginManifest.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(issues.isEmpty, "\(issues)")
    }

    @Test func unknownKeysInPaginationAndPagesAreRefused() throws {
        for key in ["pagination", "pages"] {
            let data = try Self.object {
                var feed = $0["feed"] as! [String: Any]
                feed[key] = key == "pagination" ? ["type": "page", "maxPages": 2, "bogus": 1] : ["bogus": 1]
                $0["feed"] = feed
            }
            do {
                _ = try PluginManifest.read(data)
                Issue.record("\(key) with an unknown key read")
            } catch {
                #expect(error.issues.map(\.path).contains("/feed/\(key)/bogus"))
            }
        }
    }

    @Test func aPostBodyAndABodyCursorReadAndRoundTrip() throws {
        let data = try Self.object {
            var feed = $0["feed"] as! [String: Any]
            feed["format"] = "json"
            feed["rowPath"] = "data.items[*]"
            feed["method"] = "POST"
            feed["errorPath"] = "errors"
            feed["body"] = ["query": "{ items { id } }", "variables": ["offset": 0, "token": "{feedToken}"]]
            feed["pagination"] = [
                "type": "offset", "maxPages": 5, "param": "variables.offset", "in": "body", "size": 100,
                "totalPath": "data.total",
            ]
            $0["feed"] = feed
        }
        let manifest = try PluginManifest.read(data)
        let feed = try #require(manifest.feed)
        #expect(feed.method == .post && feed.errorPath == "errors")
        guard case .object(let body)? = feed.body, case .string("{ items { id } }")? = body["query"] else {
            Issue.record("the body did not read")
            return
        }
        #expect(feed.pagination?.in == .body && feed.pagination?.totalPath == "data.total")
        #expect(try PluginManifest.read(try ContractCoding.encoder.encode(manifest)) == manifest)
        let issues = JSONSchemaValidator.validate(
            data, against: PluginManifest.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(issues.isEmpty, "\(issues)")
    }

    @Test func aProgramReadsDefaultsAndRoundTrips() throws {
        let data = try Self.object {
            $0["tier"] = 2
            $0["feed"] = nil
            $0["program"] = ["executable": "bin/plugin", "interpreter": "/bin/sh"]
        }
        let manifest = try PluginManifest.read(data)
        #expect(manifest.feed == nil)
        #expect(manifest.program == PluginProgram(executable: "bin/plugin", interpreter: "/bin/sh"))
        #expect(manifest.program?.allowsPost == false)
        #expect(try PluginManifest.read(ContractCoding.encoder.encode(manifest)) == manifest)
        let schema = JSONSchemaValidator.validate(
            data, against: PluginManifest.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(schema.isEmpty, "\(schema)")
    }

    @Test func aProgramKeyThatIsNotOneIsRefusedAtItsPath() throws {
        let data = try Self.object { $0["program"] = ["executable": "bin/plugin", "network": true] }
        do {
            _ = try PluginManifest.read(data)
            Issue.record("expected a refusal")
        } catch {
            #expect(error.issues.map(\.path) == ["/program/network"])
        }
    }
}
