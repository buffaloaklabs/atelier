import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Paged and POSTed feeds over a stand-in network (decisions 941 and 945): every kind of pagination, and that a run cut
/// short for any reason is written incomplete and drops nothing.
@Suite("PluginPagination")
struct PluginPaginationTests {
    static let secret = PluginRunnerTests.secret
    static let base = "https://feeds.example.com/items?token=\(secret)"

    static func manifest(_ edit: (inout PluginManifest) -> Void = { _ in }) -> PluginManifest {
        PluginManifestDocumentValidatorTests.json {
            $0.id = "example-feed"
            $0.network.maxRecords = 100
            $0.feed?.url = "https://feeds.example.com/items?token={feedToken}"
            $0.feed?.fields["deleted"] = .column("gone")
            edit(&$0)
        }
    }

    static func items(_ ids: [String], deleted: Set<String> = [], extra: String = "") -> Data {
        let rows = ids.map { id in
            let gone = deleted.contains(id) ? #","gone":true"# : ""
            return #"{"id":"\#(id)","title":"Example \#(id)","link":"https://shop.example.com/\#(id)"\#(gone)}"#
        }
        return Data(#"{"data":{"items":[\#(rows.joined(separator: ","))]\#(extra)}}"#.utf8)
    }

    static func page(_ ids: [String], headers: [String: String] = [:], extra: String = "") -> StandInTransport.Stub {
        .body(items(ids, extra: extra), status: 200, headers: headers)
    }

    static func ids(_ summary: PluginRunSummary) throws -> [String] {
        CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: "example-feed").products.map(\.itemID)
    }

    // MARK: Each kind

    @Test func aLinkHeaderIsFollowedToItsEnd() async throws {
        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport([
                Self.base: Self.page(
                    ["A", "B"], headers: ["Link": #"<https://feeds.example.com/items?cursor=2>; rel="next""#]),
                "https://feeds.example.com/items?cursor=2": Self.page(
                    ["C"], headers: ["Link": #"</items?cursor=3>; rel="next", <x>; rel="prev""#]),
                "https://feeds.example.com/items?cursor=3": Self.page(["D"]),
            ]), manifest: Self.manifest { $0.feed?.pagination = .init(type: .linkHeader, maxPages: 5) })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(try Self.ids(summary) == ["A", "B", "C", "D"] && summary.complete && summary.requests == 3)
    }

    /// An unstable order repeats an item across pages and so skips another: the run is incomplete (decision 1008).
    @Test func pagesThatRepeatAnItemLeaveTheRunIncomplete() async throws {
        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport([
                Self.base: Self.page(
                    ["A", "B"], headers: ["Link": #"<https://feeds.example.com/items?cursor=2>; rel="next""#]),
                "https://feeds.example.com/items?cursor=2": Self.page(["B", "C"]),
            ]), manifest: Self.manifest { $0.feed?.pagination = .init(type: .linkHeader, maxPages: 5) })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(try Self.ids(summary) == ["A", "B", "C"])
        #expect(!summary.complete)
    }

    @Test func aNextAddressInTheBodyIsFollowed() async throws {
        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport([
                Self.base: Self.page(["A"], extra: #","links":{"next":"https://feeds.example.com/items?n=2"}"#),
                "https://feeds.example.com/items?n=2": Self.page(["B"], extra: #","links":{"next":null}"#),
            ]),
            manifest: Self.manifest {
                $0.feed?.pagination = .init(type: .nextURLPath, maxPages: 5, path: "data.links.next")
            })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(try Self.ids(summary) == ["A", "B"] && summary.complete)
    }

    @Test func anOffsetInTheURLAdvancesBySizeAndStopsAtTheTotal() async throws {
        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport([
                Self.base + "&offset=0&limit=2": Self.page(["A", "B"], extra: #","total":3"#),
                Self.base + "&offset=2&limit=2": Self.page(["C"], extra: #","total":3"#),
            ]),
            manifest: Self.manifest {
                $0.feed?.pagination = .init(
                    type: .offset, maxPages: 5, param: "offset", sizeParam: "limit", size: 2, totalPath: "data.total")
            })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(try Self.ids(summary) == ["A", "B", "C"] && summary.complete && summary.requests == 2)
    }

    @Test func anOffsetEndsOnAnEmptyPage() async throws {
        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport([
                Self.base + "&offset=0": Self.page(["A", "B"]), Self.base + "&offset=2": Self.page(["C"]),
                Self.base + "&offset=3": Self.page([]),
            ]), manifest: Self.manifest { $0.feed?.pagination = .init(type: .offset, maxPages: 9, param: "offset") })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(try Self.ids(summary) == ["A", "B", "C"] && summary.complete && summary.requests == 3)
    }

    @Test func aPageNumberStartsWhereTheManifestSays() async throws {
        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport([
                Self.base + "&page=1&per=2": Self.page(["A", "B"]), Self.base + "&page=2&per=2": Self.page(["C"]),
            ]),
            manifest: Self.manifest {
                $0.feed?.pagination = .init(
                    type: .page, maxPages: 9, param: "page", sizeParam: "per", size: 2, start: 1)
            })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(try Self.ids(summary) == ["A", "B", "C"] && summary.complete)
    }

    // MARK: A cursor in a POST body

    static func graphQL(_ manifest: inout PluginManifest) {
        manifest.feed?.url = "https://feeds.example.com/query"
        manifest.feed?.method = .post
        manifest.feed?.errorPath = "errors"
        manifest.feed?.body = .object([
            "query": .string("query { items(limit: $limit) { id } }"),
            "variables": .object(["company": .string("{feedToken}"), "offset": .number(0), "limit": .number(2)]),
        ])
        manifest.feed?.headers = ["Authorization": "Bearer {feedToken}"]
        manifest.feed?.pagination = .init(
            type: .offset, maxPages: 5, param: "variables.offset", sizeParam: "variables.limit", size: 2, in: .body,
            totalPath: "data.total")
    }

    static func sent(_ request: HTTPRequest) -> [String: Any] {
        (request.body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
    }

    @Test func anOffsetInAPostBodyAdvancesInTheVariables() async throws {
        let transport = StandInTransport(sequences: [
            "https://feeds.example.com/query": [
                Self.page(["A", "B"], extra: #","total":3"#), Self.page(["C"], extra: #","total":3"#),
            ]
        ])
        let rig = try PluginRunnerTests.Rig(transport: transport, manifest: Self.manifest(Self.graphQL))
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(try Self.ids(summary) == ["A", "B", "C"] && summary.complete)
        let requests = transport.requests
        #expect(requests.count == 2 && requests.allSatisfy { $0.method == "POST" })
        #expect(requests[0].headers["Content-Type"] == "application/json")
        #expect(requests[0].headers["Authorization"] == "Bearer \(Self.secret)")
        let variables = try #require(Self.sent(requests[0])["variables"] as? [String: Any])
        #expect(variables["offset"] as? Int == 0 && variables["limit"] as? Int == 2)
        #expect(variables["company"] as? String == Self.secret)
        #expect((Self.sent(requests[1])["variables"] as? [String: Any])?["offset"] as? Int == 2)
        #expect((Self.sent(requests[1])["query"] as? String)?.contains("$limit") == true)
    }

    @Test func aPageTokenIsReadFromTheResponseIntoTheBody() async throws {
        let transport = StandInTransport(sequences: [
            "https://feeds.example.com/query": [
                Self.page(["A"], extra: #","next":"tok-2""#), Self.page(["B"], extra: #","next":"tok-3""#),
                Self.page(["C"], extra: #","next":null"#),
            ]
        ])
        let rig = try PluginRunnerTests.Rig(
            transport: transport,
            manifest: Self.manifest {
                Self.graphQL(&$0)
                $0.feed?.pagination = .init(
                    type: .token, maxPages: 5, param: "variables.pageToken", in: .body, tokenPath: "data.next")
            })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(try Self.ids(summary) == ["A", "B", "C"] && summary.complete)
        let tokens = transport.requests.map { (Self.sent($0)["variables"] as? [String: Any])?["pageToken"] as? String }
        #expect(tokens == [nil, "tok-2", "tok-3"])
    }

    @Test func aRepeatedTokenStopsTheRunIncomplete() async throws {
        let transport = StandInTransport(sequences: [
            "https://feeds.example.com/query": [
                Self.page(["A"], extra: #","next":"same""#), Self.page(["B"], extra: #","next":"same""#),
                Self.page(["C"], extra: #","next":"same""#),
            ]
        ])
        let rig = try PluginRunnerTests.Rig(
            transport: transport,
            manifest: Self.manifest {
                Self.graphQL(&$0)
                $0.feed?.pagination = .init(
                    type: .token, maxPages: 9, param: "variables.pageToken", in: .body, tokenPath: "data.next")
            })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(!summary.complete && transport.requests.count == 2)
        #expect(summary.problems.contains { $0.contains("same page token") })
    }

    @Test func aGraphQLErrorInA200IsAFailureNotAnEmptyPage() async throws {
        let errors = Data(#"{"errors":[{"message":"bad company \#(Self.secret)"}],"data":null}"#.utf8)
        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport(["https://feeds.example.com/query": .body(errors)]),
            manifest: Self.manifest(Self.graphQL))
        defer { rig.clean() }
        do {
            _ = try await rig.runner().run("example-feed")
            Issue.record("a response with errors was read")
        } catch {
            let text = error.description
            #expect(text.contains("bad company") && !text.contains(Self.secret))
        }
        #expect(rig.files().isEmpty)
    }

    @Test func aSecretWithQuotesAndBackslashesIsRedactedWhereAServerEchoesTheBody() async throws {
        let secret = #"se"cr\et/tok1"#
        let escaped = try String(
            decoding: JSONSerialization.data(withJSONObject: [secret]), as: UTF8.self
        ).dropFirst(2).dropLast(2)
        let echo = "invalid body {\"company\": \"\(escaped)\"}"
        let errors = try JSONSerialization.data(withJSONObject: ["errors": [["message": echo]]])
        for stub in [
            StandInTransport.Stub.body(errors), .failure(.unreachable("could not send \(escaped)")),
        ] {
            let rig = try PluginRunnerTests.Rig(
                transport: StandInTransport(["https://feeds.example.com/query": stub]), hasSecret: false,
                manifest: Self.manifest(Self.graphQL))
            defer { rig.clean() }
            try rig.secrets.save(secret, plugin: "example-feed", key: "feedToken")
            do {
                _ = try await rig.runner().run("example-feed")
                Issue.record("the run read an error as a page")
            } catch {
                let text = "\(error)"
                #expect(text.contains("[redacted]") && !text.contains("tok1") && !text.contains("se\"cr"), "\(text)")
            }
            let body = String(decoding: rig.transport.requests[0].body ?? Data(), as: UTF8.self)
            #expect(body.contains(#"se\"cr\\et"#), "the body carries the secret JSON-escaped")
        }
    }

    @Test func aGraphQLErrorOnALaterPageEndsTheRunIncomplete() async throws {
        let errors = Data(#"{"errors":[{"message":"rate limited"}]}"#.utf8)
        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport(sequences: [
                "https://feeds.example.com/query": [Self.page(["A", "B"], extra: #","total":9"#), .body(errors)]
            ]), manifest: Self.manifest(Self.graphQL))
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(try Self.ids(summary) == ["A", "B"] && !summary.complete)
        #expect(summary.problems.contains { $0.contains("rate limited") })
    }

    @Test func aPostIsNeverReplayedAfterARedirect() async throws {
        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport([
                "https://feeds.example.com/query": .body(
                    Data(), status: 307, headers: ["Location": "https://feeds.example.com/elsewhere"])
            ]), manifest: Self.manifest(Self.graphQL))
        defer { rig.clean() }
        await #expect(throws: PluginRunError.self) { _ = try await rig.runner().run("example-feed") }
        #expect(rig.transport.requests.count == 1)
    }

    // MARK: A run cut short is never complete

    @Test func aRunStoppedByMaxPagesIsIncomplete() async throws {
        let transport = StandInTransport([
            Self.base + "&offset=0": Self.page(["A", "B"]), Self.base + "&offset=2": Self.page(["C", "D"]),
            Self.base + "&offset=4": Self.page(["E"]),
        ])
        let rig = try PluginRunnerTests.Rig(
            transport: transport,
            manifest: Self.manifest { $0.feed?.pagination = .init(type: .offset, maxPages: 2, param: "offset") })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(!summary.complete && transport.requests.count == 2)
        #expect(try Self.ids(summary) == ["A", "B", "C", "D"])
        #expect(summary.problems.contains { $0.contains("maxPages") })
    }

    @Test func aPartialRunKeepsWhatAnEarlierOneListed() async throws {
        let transport = StandInTransport([
            Self.base + "&offset=0": Self.page(["A", "B"]), Self.base + "&offset=2": Self.page(["C"]),
            Self.base + "&offset=3": Self.page([]),
        ])
        let rig = try PluginRunnerTests.Rig(
            transport: transport,
            manifest: Self.manifest { $0.feed?.pagination = .init(type: .offset, maxPages: 5, param: "offset") })
        defer { rig.clean() }
        let first = try await rig.runner().run("example-feed")
        #expect(first.complete && first.products == 3)
        rig.clock.advance(60)
        transport.stub(Self.base + "&offset=0", Self.page(["A", "B"]))
        transport.stub(Self.base + "&offset=2", .body(Data(), status: 503))
        let second = try await rig.runner().run("example-feed")
        #expect(!second.complete && second.products == 3 && second.removed == 0)
        #expect(second.problems.contains { $0.contains("status 503") })
    }

    @Test func aFirstPageThatFailsIsAnError() async throws {
        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport([Self.base + "&offset=0": .body(Data(), status: 500)]),
            manifest: Self.manifest { $0.feed?.pagination = .init(type: .offset, maxPages: 5, param: "offset") })
        defer { rig.clean() }
        await #expect(throws: PluginRunError.self) { _ = try await rig.runner().run("example-feed") }
    }

    @Test func aNextAddressOnAnUndeclaredHostIsRefusedAndTheRunIncomplete() async throws {
        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport([
                Self.base: Self.page(["A"], headers: ["Link": #"<https://evil.example.org/items>; rel="next""#])
            ]), manifest: Self.manifest { $0.feed?.pagination = .init(type: .linkHeader, maxPages: 5) })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(!summary.complete && rig.transport.requests.count == 1)
        #expect(summary.problems.contains { $0.contains("may not fetch") })
    }

    @Test func aNextAddressAlreadyReadStopsTheRun() async throws {
        let loop = ["Link": #"<https://feeds.example.com/items?c=1>; rel="next""#]
        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport([
                Self.base: Self.page(["A"], headers: loop),
                "https://feeds.example.com/items?c=1": Self.page(["B"], headers: loop),
            ]), manifest: Self.manifest { $0.feed?.pagination = .init(type: .linkHeader, maxPages: 9) })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(!summary.complete && summary.requests == 2)
    }

    @Test func aSecretHeaderIsNotSentToAnotherHost() async throws {
        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport([
                Self.base: Self.page(["A"], headers: ["Link": #"<https://img.example.com/items?c=1>; rel="next""#]),
                "https://img.example.com/items?c=1": Self.page(["B"]),
            ]),
            manifest: Self.manifest {
                $0.feed?.headers = ["Authorization": "Bearer {feedToken}", "Accept": "application/json"]
                $0.feed?.pagination = .init(type: .linkHeader, maxPages: 5)
            })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(summary.complete)
        let requests = rig.transport.requests
        #expect(requests[0].headers["Authorization"] != nil)
        #expect(requests[1].headers["Authorization"] == nil && requests[1].headers["Accept"] == "application/json")
    }

    @Test func aLimitStopsRequestingAndIsIncomplete() async throws {
        let transport = StandInTransport([
            Self.base + "&offset=0": Self.page(["A", "B"]), Self.base + "&offset=2": Self.page(["C", "D"]),
        ])
        let rig = try PluginRunnerTests.Rig(
            transport: transport,
            manifest: Self.manifest { $0.feed?.pagination = .init(type: .offset, maxPages: 5, param: "offset") })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed", limit: 2)
        #expect(!summary.complete && transport.requests.count == 1 && summary.products == 2)
    }

    @Test func maxRecordsCutsAcrossPages() async throws {
        let transport = StandInTransport([
            Self.base + "&offset=0": Self.page(["A", "B"]), Self.base + "&offset=2": Self.page(["C", "D"]),
        ])
        let rig = try PluginRunnerTests.Rig(
            transport: transport,
            manifest: Self.manifest {
                $0.network.maxRecords = 3
                $0.feed?.pagination = .init(type: .offset, maxPages: 5, param: "offset")
            })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(!summary.complete && summary.products == 3)
    }

    @Test func aFeedsOwnDeletesLeaveTheCompleteSnapshotAndTheMergedOne() async throws {
        let transport = StandInTransport([Self.base: .body(Self.items(["A", "B", "C"]))])
        let rig = try PluginRunnerTests.Rig(transport: transport, manifest: Self.manifest())
        defer { rig.clean() }
        _ = try await rig.runner().run("example-feed")
        rig.clock.advance(60)
        transport.stub(Self.base, .body(Self.items(["A", "B", "C"], deleted: ["B"])))
        let complete = try await rig.runner().run("example-feed")
        #expect(try Self.ids(complete) == ["A", "C"] && complete.complete)
        rig.clock.advance(60)
        let limited = try await rig.runner().run("example-feed", limit: 1)
        #expect(!limited.complete && limited.products == 2)
        #expect(try Self.ids(limited) == ["A", "C"])
    }

    @Test func anXMLFeedIsReadAndAWebPageIsNot() async throws {
        let xml =
            #"<?xml version="1.0"?><catalog><product id="X1"><t>One</t><l>https://shop.example.com/1</l></product></catalog>"#
        let manifest = Self.manifest {
            $0.feed?.format = .xml
            $0.feed?.rowPath = "catalog.product"
            $0.feed?.fields = ["itemID": .column("@id"), "name": .column("t"), "pageURL": .column("l")]
        }
        let ok = try PluginRunnerTests.Rig(
            transport: StandInTransport([Self.base: .body(Data(xml.utf8))]), manifest: manifest)
        defer { ok.clean() }
        let summary = try await ok.runner().run("example-feed")
        #expect(try Self.ids(summary) == ["X1"] && summary.complete)
        let page = try PluginRunnerTests.Rig(
            transport: StandInTransport([Self.base: .body(Data("<!DOCTYPE html><html></html>".utf8))]),
            manifest: manifest)
        defer { page.clean() }
        await #expect(throws: PluginRunError.self) { _ = try await page.runner().run("example-feed") }
    }

    // MARK: Review fixes (decisions 947 to 949)

    @Test func aShortPageWhoseTotalSaysMoreRemainsContinuesByWhatWasRead() async throws {
        let transport = StandInTransport([
            Self.base + "&offset=0&limit=2": Self.page(["A"], extra: #","total":3"#),
            Self.base + "&offset=1&limit=2": Self.page(["B", "C"], extra: #","total":3"#),
        ])
        let rig = try PluginRunnerTests.Rig(
            transport: transport,
            manifest: Self.manifest {
                $0.feed?.pagination = .init(
                    type: .offset, maxPages: 5, param: "offset", sizeParam: "limit", size: 2, totalPath: "data.total")
            })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(try Self.ids(summary) == ["A", "B", "C"] && summary.complete)
    }

    @Test func noProgressWhileTheTotalSaysMoreRemainsIsIncomplete() async throws {
        let transport = StandInTransport([
            Self.base + "&offset=0": Self.page(["A", "B"], extra: #","total":5"#),
            Self.base + "&offset=2": Self.page([], extra: #","total":5"#),
        ])
        let rig = try PluginRunnerTests.Rig(
            transport: transport,
            manifest: Self.manifest {
                $0.feed?.pagination = .init(type: .offset, maxPages: 5, param: "offset", totalPath: "data.total")
            })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(!summary.complete && summary.products == 2)
        #expect(summary.problems.contains { $0.contains("total is 5") })
    }

    @Test func aTotalThatIsNotAWholeNumberIsReportedAndLeavesTheRunIncomplete() async throws {
        let transport = StandInTransport([
            Self.base + "&offset=0": Self.page(["A", "B"], extra: #","total":"1,000""#)
        ])
        let rig = try PluginRunnerTests.Rig(
            transport: transport,
            manifest: Self.manifest {
                $0.feed?.pagination = .init(type: .offset, maxPages: 5, param: "offset", totalPath: "data.total")
            })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(!summary.complete && summary.problems.contains { $0.contains("not a whole number") })
    }

    @Test func aTokenWithPlusAndEqualsIsEncodedAndAnEncodedQueryIsLeftAlone() async throws {
        let url = "https://feeds.example.com/items?token=\(Self.secret)&q=a%2Bb"
        let transport = StandInTransport([
            url: Self.page(["A"], extra: #","next":"a+b==""#),
            url + "&pageToken=a%2Bb%3D%3D": Self.page(["B"], extra: #","next":null"#),
        ])
        let rig = try PluginRunnerTests.Rig(
            transport: transport,
            manifest: Self.manifest {
                $0.feed?.url = "https://feeds.example.com/items?token={feedToken}&q=a%2Bb"
                $0.feed?.pagination = .init(type: .token, maxPages: 5, param: "pageToken", tokenPath: "data.next")
            })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(try Self.ids(summary) == ["A", "B"] && summary.complete)
        #expect(transport.requests[1].url.absoluteString.hasSuffix("q=a%2Bb&pageToken=a%2Bb%3D%3D"))
    }

    @Test func anXMLFeedsEmptyLastPageIsTheEnd() async throws {
        func xml(_ ids: [String]) -> StandInTransport.Stub {
            let rows = ids.map { #"<product id="\#($0)"><t>T</t><l>https://shop.example.com/\#($0)</l></product>"# }
            return .body(Data(("<?xml version=\"1.0\"?><catalog>" + rows.joined() + "</catalog>").utf8))
        }
        let transport = StandInTransport([
            Self.base + "&offset=0": xml(["X1", "X2"]), Self.base + "&offset=2": xml([]),
        ])
        let rig = try PluginRunnerTests.Rig(
            transport: transport,
            manifest: Self.manifest {
                $0.feed?.format = .xml
                $0.feed?.rowPath = "catalog.product"
                $0.feed?.fields = ["itemID": .column("@id"), "name": .column("t"), "pageURL": .column("l")]
                $0.feed?.pagination = .init(type: .offset, maxPages: 5, param: "offset")
            })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(try Self.ids(summary) == ["X1", "X2"] && summary.complete)
    }

    @Test func aResponseOverTheDocumentLimitIsRefusedAndALaterOneEndsTheRunIncomplete() async throws {
        let big = Self.items((1...40).map { "ID\($0)" })
        let transport = StandInTransport([Self.base: .body(big)])
        let rig = try PluginRunnerTests.Rig(
            transport: transport, manifest: Self.manifest { $0.network.maxDocumentBytes = 1_000 })
        defer { rig.clean() }
        await #expect(throws: PluginRunError.self) { _ = try await rig.runner().run("example-feed") }
        let paged = StandInTransport([
            Self.base + "&offset=0": Self.page(["A"]), Self.base + "&offset=1": .body(big),
        ])
        let second = try PluginRunnerTests.Rig(
            transport: paged,
            manifest: Self.manifest {
                $0.network.maxDocumentBytes = 1_000
                $0.feed?.pagination = .init(type: .offset, maxPages: 5, param: "offset")
            })
        defer { second.clean() }
        let summary = try await second.runner().run("example-feed")
        #expect(!summary.complete && summary.products == 1)
        #expect(summary.problems.contains { $0.contains("document limit") })
    }

    @Test func aPostBodyIsNotSentToAnotherHost() async throws {
        let transport = StandInTransport([
            "https://feeds.example.com/query": Self.page(
                ["A"], headers: ["Link": #"<https://img.example.com/query>; rel="next""#])
        ])
        let rig = try PluginRunnerTests.Rig(
            transport: transport,
            manifest: Self.manifest {
                Self.graphQL(&$0)
                $0.feed?.pagination = .init(type: .linkHeader, maxPages: 5)
            })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(!summary.complete && transport.requests.count == 1)
        #expect(summary.problems.contains { $0.contains("another host") })
    }

    @Test func aLinkHeaderIsReadPastCommasInQuotedParameters() {
        let header =
            #"<https://feeds.example.com/p?c=1>; rel="prev"; title="a, b", "#
            + #"<https://feeds.example.com/p?c=3>; title="one, two, rel=\"next\""; rel="next"; x="y,z""#
        #expect(LinkHeader.next(in: header) == "https://feeds.example.com/p?c=3")
        #expect(LinkHeader.next(in: #"<a>; rel="prev", <b>; rel="last""#) == nil)
        #expect(LinkHeader.next(in: #"<a>; rel=next"#) == "a")
        #expect(LinkHeader.next(in: #"<a?x=1,2>; rel="next""#) == "a?x=1,2")
    }

    @Test func aCompleteRunAppliesDeletesFromALaterPage() async throws {
        let link2 = ["Link": #"<https://feeds.example.com/items?c=2>; rel="next""#]
        let link3 = ["Link": #"<https://feeds.example.com/items?c=3>; rel="next""#]
        let transport = StandInTransport([
            Self.base: .body(Self.items(["A", "B"]), status: 200, headers: link2),
            "https://feeds.example.com/items?c=2": .body(Self.items(["C"]), status: 200, headers: link3),
            "https://feeds.example.com/items?c=3": .body(Self.items(["B", "D"], deleted: ["B"])),
        ])
        let rig = try PluginRunnerTests.Rig(
            transport: transport,
            manifest: Self.manifest { $0.feed?.pagination = .init(type: .linkHeader, maxPages: 5) })
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        // A page that repeated "A" would leave the run incomplete (decision 1008), so the last page brings "D".
        #expect(try Self.ids(summary) == ["A", "C", "D"] && summary.complete)
    }

    @Test func deletesAreDeduplicatedAndCappedAndAFeedOfOnlyDeletesIsValid() async throws {
        var accumulator = FeedTranslator.Accumulator(
            feed: PluginManifestDocumentValidatorTests.json {
                $0.feed?.fields["deleted"] = .column("gone")
            }.feed!, source: "example-feed", fetchedAt: Date(), gate: URLGate(hosts: ["feeds.example.com"]),
            redactor: SecretRedactor(secrets: []))
        let ids = ["D1", "D2", "D1", "D3", "D4"]
        accumulator.add(Self.items(ids, deleted: Set(ids)), maxRecords: 2)
        let result = accumulator.finish(paginationEnded: true)
        #expect(result.deletes == ["D1", "D2"] && result.deleteOverflow && !result.reachedEnd)

        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport([Self.base: .body(Self.items(["A", "B"]))]), manifest: Self.manifest())
        defer { rig.clean() }
        _ = try await rig.runner().run("example-feed")
        rig.clock.advance(60)
        rig.transport.stub(Self.base, .body(Self.items(["A"], deleted: ["A"])))
        let only = try await rig.runner().run("example-feed")
        #expect(only.products == 0)
    }
}
