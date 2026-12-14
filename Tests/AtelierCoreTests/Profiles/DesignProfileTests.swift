import AtelierCore
import Foundation
import Testing

struct DesignProfileTests {
    // MARK: - The contract and its schema

    @Test func aProfileRoundTripsAndValidatesAgainstItsSchema() throws {
        let profile = ProfileTestSupport.sample()  // one source, two tendencies, one entry in each section
        let data = try ContractCoding.encoder.encode(profile)
        #expect(try ContractCoding.decoder.decode(DesignProfile.self, from: data) == profile)
        let schema = try #require(ContractSchemas.all.first { $0.name == "DesignProfile" }).schema
        #expect(JSONSchemaValidator.validate(data, against: schema, definitions: ContractSchemas.definitions).isEmpty)
        #expect(try profile.validated() == profile)
    }

    private struct ProfileBeforeCoveringGuidance: Encodable {
        var schemaVersion: Int
        var id: String
        var title: String
        var kind: DesignProfile.Kind
        var summary: String
        var version: Int
        var living: Bool?
        var sources: [ProfileSource]
        var tendencies: [Tendency]
        var allowsRugsOffDirections: Bool
        var allowsAngledFurniture: Bool
        var selection: ProfileSelection
        var palette: [NamedColor]
        var materials: [String]
        var arrangement: [GuidanceEntry]
        var avoid: [GuidanceEntry]
    }

    @Test func aProfileWithoutCoveringGuidanceKeepsVersionOneAndEncodesAsBefore() throws {
        #expect(DesignProfile.currentSchemaVersion == 2)
        let sample = ProfileTestSupport.sample()
        #expect(sample.coveringGuidance == nil)
        #expect(sample.schemaVersion == 1)
        #expect(sample.lowestSchemaVersion == 1)
        let encoded = try ContractCoding.encoder.encode(sample)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("coveringGuidance"))
        let before = ProfileBeforeCoveringGuidance(
            schemaVersion: sample.schemaVersion, id: sample.id, title: sample.title, kind: sample.kind,
            summary: sample.summary, version: sample.version, living: sample.living, sources: sample.sources,
            tendencies: sample.tendencies, allowsRugsOffDirections: sample.allowsRugsOffDirections,
            allowsAngledFurniture: sample.allowsAngledFurniture, selection: sample.selection, palette: sample.palette,
            materials: sample.materials, arrangement: sample.arrangement, avoid: sample.avoid)
        #expect(encoded == (try ContractCoding.encoder.encode(before)))

        // Clearing covering guidance lowers the schema version back to 1 on validation.
        var withCoveringGuidance = ProfileTestSupport.profile(
            sources: sample.sources, tendencies: sample.tendencies, arrangement: sample.arrangement,
            avoid: sample.avoid,
            coveringGuidance: [GuidanceEntry(text: "Linen curtains.", sourceID: "made-up-book")])
        #expect(withCoveringGuidance.schemaVersion == 2)
        withCoveringGuidance.coveringGuidance = nil
        #expect(try withCoveringGuidance.validated().schemaVersion == 1)
    }

    @Test func theSchemaRefusesAnUnknownKey() throws {
        var object = try jsonObject(ContractCoding.encoder.encode(ProfileTestSupport.sample()))
        object["color"] = "red"
        let data = try JSONSerialization.data(withJSONObject: object)
        let issues = JSONSchemaValidator.validate(
            data, against: DesignProfile.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(issues.map(\.path) == ["/color"])
    }

    @Test func targetFindsTheTendencyForAMeasure() {
        let profile = ProfileTestSupport.sample()
        #expect(profile.target(.plants) == Tendency(measure: .plants, minimum: 1, maximum: 2))
        #expect(profile.target(.rugs) == nil)
    }

    @Test func aTendencyContainsWhatLiesWithinItsBounds() {
        let between = Tendency(measure: .plants, minimum: 1, maximum: 2)
        #expect(between.contains(1) && between.contains(1.5) && between.contains(2))
        #expect(!between.contains(0.99) && !between.contains(2.01))
        let atLeast = Tendency(measure: .openFloor, minimum: 0.6, maximum: nil)
        #expect(atLeast.contains(0.6) && atLeast.contains(1) && !atLeast.contains(0.59))
        let atMost = Tendency(measure: .tallPieces, minimum: nil, maximum: 1)
        #expect(atMost.contains(0) && atMost.contains(1) && !atMost.contains(2))
    }

    @Test func everyMeasureBelongsToOneDimensionAndEveryDimensionHasAMeasure() {
        let dimensions = Set(TendencyMeasure.allCases.map(\.dimension))
        #expect(dimensions == Set(TendencyDimension.allCases))
        #expect(TendencyMeasure.allCases.count == 19)
        // A dimension with one reading shares its name with that reading; `lightSources`, `storage` and `zones` have
        // two readings named apart from them.
        for dimension in TendencyDimension.allCases {
            let measures = TendencyMeasure.allCases.filter { $0.dimension == dimension }
            let named = measures.contains { $0.rawValue == dimension.rawValue }
            #expect(named || [.lightSources, .storage, .zones].contains(dimension))
        }
        #expect(TendencyMeasure.lampsPerTenSquareMeters.unit == .perTenSquareMeters)
        #expect(TendencyMeasure.seatingGroups.unit == .count)
        #expect(TendencyMeasure.openFloor.unit == .ratio)
        #expect(TendencyMeasure.diningGap.unit == .meters)
        #expect(TendencyMeasure.focalAxisOffset.unit == .meters)
        #expect(TendencyMeasure.focalAxisOffset.dimension == .symmetry)
    }

    /// `LayoutProvenance` as it was before `profileID`, to compare encodings with.
    private struct ProvenanceBeforeProfiles: Encodable {
        var path: LayoutProvenance.Path
        var model: String?
        var createdAt: Date
    }

    @Test func layoutProvenanceWithoutProfileEncodesAsBefore() throws {
        // Every fixture layout's provenance with no profile encodes byte for byte as the type without `profileID`
        // did; it is the only type that changed, so every layout and report that holds one encodes as before. Only
        // the style samples name a profile (decision 284), and they are left out.
        var checked = 0
        for room in fixtureCatalog.rooms() {
            for variant in fixtureCatalog.layouts(forRoom: room) {
                let layout = try fixtureCatalog.layout(room: room, variant: variant)
                let provenance = layout.provenance
                let isStyleSample = variant.hasPrefix("style-") && variant != "style-none"
                #expect((provenance.profileID != nil) == isStyleSample, "\(room)/\(variant)")
                guard !isStyleSample else { continue }
                let before = ProvenanceBeforeProfiles(
                    path: provenance.path, model: provenance.model, createdAt: provenance.createdAt)
                let encoded = try ContractCoding.encoder.encode(provenance)
                #expect(encoded == (try ContractCoding.encoder.encode(before)), "\(room)/\(variant)")
                #expect(
                    !String(decoding: try ContractCoding.encoder.encode(layout), as: UTF8.self).contains("profileID"))
                checked += 1
            }
        }
        #expect(checked > 30)
        let withModel = LayoutProvenance(path: .direct, model: "m", createdAt: Samples.date)
        #expect(
            try ContractCoding.encoder.encode(withModel)
                == ContractCoding.encoder.encode(
                    ProvenanceBeforeProfiles(path: .direct, model: "m", createdAt: Samples.date)))
    }

    @Test func aLayoutMadeUnderAProfileRecordsItsID() throws {
        let provenance = LayoutProvenance(path: .direct, model: "m", createdAt: Samples.date, profileID: "japandi")
        let layout = Layout(
            id: "layout-1", roomID: "room-1", name: "Test", items: [], zones: [], provenance: provenance)
        let data = try ContractCoding.encoder.encode(layout)
        #expect(
            try jsonObject(data)["provenance"].flatMap { $0 as? [String: Any] }?["profileID"] as? String == "japandi")
        #expect(try ContractCoding.decoder.decode(Layout.self, from: data) == layout)
        #expect(
            JSONSchemaValidator.validate(data, against: Layout.jsonSchema, definitions: ContractSchemas.definitions)
                .isEmpty)
    }

    // MARK: - Validation

    @Test func validationReportsEveryProblem() throws {
        let profile = ProfileTestSupport.profile(
            kind: .designer,
            living: nil,
            sources: [
                ProfileSource(id: "book", citation: "A book", checked: .source),
                ProfileSource(id: "book", citation: "The same book", checked: .secondhand),
            ],
            tendencies: [
                Tendency(measure: .plants, minimum: 3, maximum: 1),
                Tendency(measure: .openFloor, minimum: 1.2, maximum: nil),
            ],
            palette: [NamedColor(name: "Not a color", hex: "#12345G")],
            arrangement: [GuidanceEntry(text: "Something.", sourceID: "missing")])
        let error = try #require(throws: ValidationError.self) { try profile.validated() }
        #expect(
            Set(error.issues.map(\.path)) == [
                "/sources/1/id", "/arrangement/0/sourceID", "/tendencies/0", "/tendencies/1/minimum", "/living",
                "/palette/0/hex",
            ])
        #expect(error.issues.count == 6)
    }

    @Test func validationRefusesLivingOffADesignerAndWhitespaceInSourceIDs() throws {
        let profile = ProfileTestSupport.profile(
            kind: .book,
            living: false,
            sources: [ProfileSource(id: "two words", citation: "A book", checked: .source)],
            arrangement: [GuidanceEntry(text: "Something.", sourceID: "a b")])
        let error = try #require(throws: ValidationError.self) { try profile.validated() }
        #expect(
            error.issues == [
                ValidationIssue(
                    path: "/sources/0/id", problem: "is 'two words'; a source ID is not empty and has no whitespace"),
                ValidationIssue(
                    path: "/arrangement/0/sourceID", problem: "is 'a b'; a source ID is not empty and has no whitespace"
                ),
                ValidationIssue(
                    path: "/living", problem: "is set on a book profile; only a designer says whether it is living"),
            ])
        // What validation refuses, the schema refuses too.
        let schemaIssues = JSONSchemaValidator.validate(
            try ContractCoding.encoder.encode(profile), against: DesignProfile.jsonSchema,
            definitions: ContractSchemas.definitions)
        #expect(Set(schemaIssues.map(\.path)) == ["/sources/0/id", "/arrangement/0/sourceID"])
    }

    @Test func aValidProfileIDMatchesTheSchemasPattern() {
        for id in ["a", "japandi", "mid-century-modern", "x9", String(repeating: "a", count: 80)] {
            #expect(DesignProfile.isValidID(id), "\(id)")
        }
        for id in ["", "A", "has space", "under_score", "trailing\n", String(repeating: "a", count: 81)] {
            #expect(!DesignProfile.isValidID(id), "\(id)")
        }
    }

    @Test func validationReportsTheSmallerProblemsToo() throws {
        let profile = ProfileTestSupport.profile(
            id: "Not An ID",
            tendencies: [
                Tendency(measure: .plants, minimum: -1, maximum: nil),
                Tendency(measure: .plants, minimum: 1, maximum: nil),
                Tendency(measure: .lampsPerTenSquareMeters, minimum: nil, maximum: .infinity),
                Tendency(measure: .rugs, minimum: nil, maximum: nil),
            ])
        let error = try #require(throws: ValidationError.self) { try profile.validated() }
        #expect(
            error.issues.map(\.path) == [
                "/id", "/tendencies/0/minimum", "/tendencies/1/measure", "/tendencies/2/maximum", "/tendencies/3",
            ])
    }

    @Test func aProfileNeedsATendencyOrAnEntry() throws {
        let error = try #require(throws: ValidationError.self) { try ProfileTestSupport.profile().validated() }
        #expect(error.issues.map(\.path) == [""])
        let tendencyOnly = ProfileTestSupport.profile(tendencies: [Tendency(measure: .rugs, minimum: 1, maximum: nil)])
        #expect(try tendencyOnly.validated() == tendencyOnly)
        let entryOnly = ProfileTestSupport.profile(avoid: [GuidanceEntry(text: "Clutter.", sourceID: nil)])
        #expect(try entryOnly.validated() == entryOnly)
    }

    @Test func anIDOfEightyCharactersIsTheLongestAllowed() throws {
        let tendencies = [Tendency(measure: .rugs, minimum: 1, maximum: nil)]
        let longest = ProfileTestSupport.profile(id: String(repeating: "a", count: 80), tendencies: tendencies)
        #expect(try longest.validated() == longest)
        let tooLong = ProfileTestSupport.profile(id: String(repeating: "a", count: 81), tendencies: tendencies)
        #expect(throws: ValidationError.self) { try tooLong.validated() }
    }

    @Test func warningsNameUnsourcedEntriesAndSecondhandSources() {
        #expect(ProfileTestSupport.sample().warnings == [.unsourcedEntries(count: 1)])
        let secondhand = ProfileTestSupport.profile(
            sources: [
                ProfileSource(id: "a", citation: "A", checked: .secondhand),
                ProfileSource(id: "b", citation: "B", checked: .unverified),
            ],
            arrangement: [
                GuidanceEntry(text: "One.", sourceID: nil), GuidanceEntry(text: "Two.", sourceID: "a"),
            ],
            avoid: [GuidanceEntry(text: "Three.", sourceID: nil)])
        #expect(secondhand.warnings == [.unsourcedEntries(count: 2), .onlySecondhandSources])
        let checked = ProfileTestSupport.profile(
            sources: [ProfileSource(id: "a", citation: "A", checked: .source)],
            arrangement: [GuidanceEntry(text: "One.", sourceID: "a")])
        #expect(checked.warnings.isEmpty)
    }

    // MARK: - Front matter

    @Test func frontMatterIsTheYAMLBetweenTheFirstTwoRuleLines() throws {
        let (json, body) = try FrontMatter.split("---\nid: x\nversion: 2\n---\n## Arrangement\n")
        let object = try JSONSerialization.jsonObject(with: json) as? [String: Any]
        #expect(object?["id"] as? String == "x")
        #expect(object?["version"] as? Int == 2)
        #expect(body == "## Arrangement\n")
        #expect(throws: FrontMatterError.missingClosing) { try FrontMatter.split("---\nid: x\n") }
    }

    @Test func aFileMustOpenWithARuleLine() {
        #expect(throws: FrontMatterError.missingOpening) { try FrontMatter.split("id: x\n---\n") }
        #expect(throws: FrontMatterError.missingOpening) { try FrontMatter.split("--- \nid: x\n---\n") }
        #expect(throws: FrontMatterError.missingOpening) { try FrontMatter.split("") }
    }

    @Test func onlyALineThatIsExactlyThreeDashesClosesIt() throws {
        let (json, body) = try FrontMatter.split("---\ntitle: \"---\"\nnotes: |\n  ---\n---")
        #expect(try jsonObject(json)["title"] as? String == "---")
        #expect(try jsonObject(json)["notes"] as? String == "---\n")
        #expect(body == "")
    }

    @Test func aCRLFFileReadsAsItsLFCopy() throws {
        let lf = ProfileTestSupport.file()
        let crlf = lf.replacingOccurrences(of: "\n", with: "\r\n")
        #expect(try DesignProfile.parse(crlf, path: "p.md") == DesignProfile.parse(lf, path: "p.md"))
        #expect(try FrontMatter.split(crlf).json == FrontMatter.split(lf).json)
        let oldMac = lf.replacingOccurrences(of: "\n", with: "\r")
        #expect(try DesignProfile.parse(oldMac, path: "p.md") == ProfileTestSupport.sample())

        let badBody = ProfileTestSupport.file(body: "\n## Avoid\n\n- No citation.\n")
        let lfError = try #require(throws: PlaybookError.self) { try DesignProfile.parse(badBody, path: "p.md") }
        let crlfError = try #require(throws: PlaybookError.self) {
            try DesignProfile.parse(badBody.replacingOccurrences(of: "\n", with: "\r\n"), path: "p.md")
        }
        #expect(crlfError == lfError)
        #expect(lfError.line == lineNumber(of: "- No citation.", in: badBody))

        let badYAML = "---\nid: x\ntitle: a: b\n---\n"
        let lfYAML = try #require(throws: FrontMatterError.self) { try FrontMatter.split(badYAML) }
        let crlfYAML = try #require(throws: FrontMatterError.self) {
            try FrontMatter.split(badYAML.replacingOccurrences(of: "\n", with: "\r\n"))
        }
        #expect(crlfYAML == lfYAML)
        #expect(crlfYAML.line == 3)
    }

    @Test func aDuplicatedKeyIsReportedAtItsFirstOccurrence() {
        #expect(
            throws: FrontMatterError.invalidYAML(line: 3, message: "the key 'a' appears more than once in one mapping")
        ) { try FrontMatter.split("---\nid: x\na: 1\nb: 2\na: 3\n---\n") }
        #expect(
            throws: FrontMatterError.invalidYAML(
                line: 2, message: "the keys 'a' and 'b' each appear more than once in one mapping")
        ) { try FrontMatter.split("---\na: 1\nb: 2\na: 3\nb: 4\n---\n") }
        #expect(
            throws: FrontMatterError.invalidYAML(line: 3, message: "the key '1' appears more than once in one mapping")
        ) { try FrontMatter.split("---\nid: x\n1: a\n\"1\": b\n---\n") }
    }

    @Test func yesAndNoStayStrings() throws {
        let yaml = """
            ---
            title: no
            a: yes
            b: on
            c: off
            d: y
            e: true
            f: false
            g: ~
            h:
            i: null
            j: "true"
            k: 'null'
            l: 12
            m: -3.5
            n: 1e3
            o: 0x1F
            p: 0o17
            q: True
            r: 012
            s: '7'
            t: TRUE
            u: False
            v: FALSE
            w: Null
            x: NULL
            z: nULL
            ---

            """
        let object = try jsonObject(FrontMatter.split(yaml).json)
        for (key, text) in [
            ("title", "no"), ("a", "yes"), ("b", "on"), ("c", "off"), ("d", "y"), ("j", "true"), ("k", "null"),
            ("s", "7"), ("z", "nULL"),
        ] {
            #expect(object[key] as? String == text, "\(key)")
        }
        #expect((object["e"] as? NSNumber).map(isBoolean) == true && object["e"] as? Bool == true)
        #expect((object["f"] as? NSNumber).map(isBoolean) == true && object["f"] as? Bool == false)
        for key in ["q", "t"] {
            #expect((object[key] as? NSNumber).map(isBoolean) == true && object[key] as? Bool == true, "\(key)")
        }
        for key in ["u", "v"] {
            #expect((object[key] as? NSNumber).map(isBoolean) == true && object[key] as? Bool == false, "\(key)")
        }
        for key in ["g", "h", "i", "w", "x"] {
            #expect(object[key] is NSNull, "\(key)")
        }
        #expect(object["l"] as? Int == 12)
        #expect(object["m"] as? Double == -3.5)
        #expect(object["n"] as? Double == 1000)
        #expect(object["o"] as? Int == 31)
        #expect(object["p"] as? Int == 15)
        #expect(object["r"] as? Int == 12)

        let profile = try DesignProfile.parse(
            ProfileTestSupport.file(
                frontMatter: ProfileTestSupport.sampleFrontMatter.replacingOccurrences(
                    of: "title: Test style", with: "title: no")),
            path: "profiles/test-style.md")
        #expect(profile.title == "no")
    }

    @Test func aNumberOutsideJSONIsAnError() throws {
        for (yaml, line) in [("---\nid: x\nn: .inf\n---\n", 3), ("---\nn: .nan\n---\n", 2)] {
            let error = try #require(throws: FrontMatterError.self) { try FrontMatter.split(yaml) }
            #expect(error.line == line)
            guard case .invalidYAML = error else {
                Issue.record("expected invalidYAML, got \(error)")
                continue
            }
        }
    }

    @Test func aJSONObjectIsValidFrontMatter() throws {
        var object = try jsonObject(ContractCoding.encoder.encode(ProfileTestSupport.sample()))
        object["arrangement"] = nil
        object["avoid"] = nil
        let json = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        let text = ProfileTestSupport.file(frontMatter: String(decoding: json, as: UTF8.self) + "\n")
        #expect(try DesignProfile.parse(text, path: "profiles/test-style.md") == ProfileTestSupport.sample())
        let yamlParsed = try jsonObject(FrontMatter.split(ProfileTestSupport.file()).json)
        let jsonParsed = try jsonObject(FrontMatter.split(text).json)
        #expect(NSDictionary(dictionary: yamlParsed) == NSDictionary(dictionary: jsonParsed))
    }

    @Test func anAliasIsRefusedWithItsLine() throws {
        let yaml = "---\nid: &name x\nsummary: plain\ntitle: *name\n---\n"
        #expect(throws: FrontMatterError.unsupportedYAML(line: 4, feature: "alias")) {
            try FrontMatter.split(yaml)
        }
    }

    @Test(arguments: [
        ("---\nid: x\ntitle: &name x\n---\n", 3, "anchor"),
        ("---\nid: x\nversion: !!int 2\n---\n", 3, "tag"),
        ("---\nid: x\ntitle: !local x\n---\n", 3, "tag"),
        ("---\nid: x\ntitle: !!str \"x\"\n---\n", 3, "tag"),
        ("---\nid: x\nlist: !!seq\n  - a\n---\n", 3, "tag"),
        ("---\nbase: {a: 1}\nmore:\n  <<: {a: 1}\n---\n", 4, "merge key"),
        ("---\nlist:\n  - a\n  - *missing\n---\n", 4, nil),
    ])
    func otherUnsupportedYAMLIsRefusedWithItsLine(yaml: String, line: Int, feature: String?) throws {
        let error = try #require(throws: FrontMatterError.self) { try FrontMatter.split(yaml) }
        #expect(error.line == line)
        if let feature {
            #expect(error == .unsupportedYAML(line: line, feature: feature))
        }
    }

    @Test func aYAMLErrorNamesItsLineInTheFile() throws {
        let error = try #require(throws: FrontMatterError.self) {
            try FrontMatter.split("---\nid: x\ntitle: a: b\nkind: style\n---\n")
        }
        guard case .invalidYAML(let line, let message) = error else {
            Issue.record("expected invalidYAML, got \(error)")
            return
        }
        #expect(line == 3)
        #expect(!message.isEmpty)
    }

    @Test func frontMatterMustBeAMapping() {
        #expect(throws: FrontMatterError.notAMapping(line: 2)) { try FrontMatter.split("---\n- a\n- b\n---\n") }
        #expect(throws: FrontMatterError.notAMapping(line: 2)) { try FrontMatter.split("---\n---\n") }
        #expect(throws: FrontMatterError.notAMapping(line: 3)) { try FrontMatter.split("---\n\njust text\n---\n") }
    }

    // MARK: - Parsing a profile file

    @Test func parsingReadsTheTwoGuidanceSections() throws {
        let profile = try DesignProfile.parse(ProfileTestSupport.file(), path: "profiles/test-style.md")
        #expect(profile == ProfileTestSupport.sample())
        #expect(
            profile.arrangement == [
                GuidanceEntry(text: "Float the sofa so the group faces the window.", sourceID: "made-up-book")
            ])
        #expect(profile.avoid == [GuidanceEntry(text: "A rug that stops short of the front legs.", sourceID: nil)])
        #expect(profile.coveringGuidance == nil)
    }

    @Test func parsingReadsTheWindowCoveringsSectionAndRaisesVersionTwo() throws {
        let body =
            ProfileTestSupport.sampleBody
            + "\n## Window coverings\n\n- Hang light-filtering linen curtains. (source: made-up-book)\n"
        let profile = try DesignProfile.parse(ProfileTestSupport.file(body: body), path: "profiles/test-style.md")
        #expect(profile.schemaVersion == 2)
        #expect(
            profile.coveringGuidance == [
                GuidanceEntry(text: "Hang light-filtering linen curtains.", sourceID: "made-up-book")
            ])
        let data = try ContractCoding.encoder.encode(profile)
        #expect(try ContractCoding.decoder.decode(DesignProfile.self, from: data) == profile)
        #expect(
            JSONSchemaValidator.validate(
                data, against: DesignProfile.jsonSchema, definitions: ContractSchemas.definitions
            ).isEmpty)

        // The support file under Tests/Support/Playbook/extra/ loads and validates as version 2.
        let supportURL = PlaybookTestSupport.extra.appendingPathComponent("with-coverings.md")
        let loaded = try DesignProfile.parse(String(contentsOf: supportURL, encoding: .utf8), path: supportURL.path)
        #expect(loaded.id == "made-up-with-coverings")
        #expect(loaded.schemaVersion == 2)
        #expect(loaded.coveringGuidance?.count == 2)

        // An empty Window coverings section and an unknown sourceID in coveringGuidance are refused.
        let empty = ProfileTestSupport.file(body: ProfileTestSupport.sampleBody + "\n## Window coverings\n")
        let emptyError = try #require(throws: PlaybookError.self) { try DesignProfile.parse(empty, path: "p.md") }
        #expect(emptyError.line == lineNumber(of: "## Window coverings", in: empty))

        let badSource = ProfileTestSupport.profile(
            coveringGuidance: [GuidanceEntry(text: "Sheer panels.", sourceID: "missing")])
        let validationError = try #require(throws: ValidationError.self) { try badSource.validated() }
        #expect(validationError.issues.map(\.path) == ["/coveringGuidance/0/sourceID"])
    }

    @Test func anEntryWithoutACitationIsAnErrorWithItsLine() throws {
        let body = ProfileTestSupport.sampleBody.replacingOccurrences(
            of: "- A rug that stops short of the front legs. (unsourced)", with: "- A rug that stops short.")
        let text = ProfileTestSupport.file(body: body)
        let error = try #require(throws: PlaybookError.self) { try DesignProfile.parse(text, path: "p.md") }
        guard case .invalidEntry(let path, let line, let message) = error else {
            Issue.record("expected invalidEntry, got \(error)")
            return
        }
        #expect(path == "p.md")
        #expect(line == lineNumber(of: "- A rug that stops short.", in: text))
        #expect(message.contains("(source: <id>)"))
    }

    @Test func anUnknownSectionIsAnError() throws {
        let text = ProfileTestSupport.file(body: ProfileTestSupport.sampleBody + "\n## Palette\n\n- Oak. (unsourced)\n")
        let error = try #require(throws: PlaybookError.self) { try DesignProfile.parse(text, path: "p.md") }
        guard case .invalidEntry(_, let line, let message) = error else {
            Issue.record("expected invalidEntry, got \(error)")
            return
        }
        #expect(line == lineNumber(of: "## Palette", in: text))
        #expect(message.contains("Palette"))
    }

    @Test func anEmptySectionIsAnError() throws {
        let text = ProfileTestSupport.file(body: "\n## Arrangement\n\n## Avoid\n\n- Clutter. (unsourced)\n")
        let error = try #require(throws: PlaybookError.self) { try DesignProfile.parse(text, path: "p.md") }
        #expect(
            error
                == .invalidEntry(
                    path: "p.md", line: lineNumber(of: "## Arrangement", in: text),
                    message: "the '## Arrangement' section is empty; give it entries"))
    }

    @Test func aRepeatedSectionAndAStrayLineAreErrors() throws {
        let repeated = ProfileTestSupport.file(
            body: ProfileTestSupport.sampleBody + "\n## Avoid\n\n- More. (unsourced)\n")
        let first = try #require(throws: PlaybookError.self) { try DesignProfile.parse(repeated, path: "p.md") }
        #expect(first.line == lineNumber(of: "## Avoid", in: repeated, occurrence: 2))
        let stray = ProfileTestSupport.file(body: "\n## Avoid\n\n- Clutter. (unsourced)\nA paragraph.\n")
        let second = try #require(throws: PlaybookError.self) { try DesignProfile.parse(stray, path: "p.md") }
        #expect(second.line == lineNumber(of: "A paragraph.", in: stray))
    }

    @Test func frontMatterProblemsCarryThePathAndLine() throws {
        let text = ProfileTestSupport.file(
            frontMatter: ProfileTestSupport.sampleFrontMatter.replacingOccurrences(
                of: "title: Test style", with: "title: &t Test style"))
        let error = try #require(throws: PlaybookError.self) { try DesignProfile.parse(text, path: "p.md") }
        guard case .frontMatter(let path, let line, _) = error else {
            Issue.record("expected frontMatter, got \(error)")
            return
        }
        #expect(path == "p.md")
        #expect(line == lineNumber(of: "title: &t Test style", in: text))
    }

    @Test func anUnknownKeyOrAGuidanceKeyInTheFrontMatterIsRefused() throws {
        let cases = [
            ("color: red\n", "/color"), ("avoid: []\n", "/avoid"), ("coveringGuidance: []\n", "/coveringGuidance"),
        ]
        for (extra, pointer) in cases {
            let text = ProfileTestSupport.file(frontMatter: ProfileTestSupport.sampleFrontMatter + extra)
            let error = try #require(throws: PlaybookError.self) { try DesignProfile.parse(text, path: "p.md") }
            guard case .invalidProfile(let path, let issues) = error else {
                Issue.record("expected invalidProfile, got \(error)")
                continue
            }
            #expect(path == "p.md")
            #expect(issues.map(\.path) == [pointer])
        }
    }

    @Test func aParsedProfileIsValidated() throws {
        let text = ProfileTestSupport.file(
            frontMatter: ProfileTestSupport.sampleFrontMatter.replacingOccurrences(
                of: "    minimum: 0.6", with: "    minimum: 1.5"))
        let error = try #require(throws: PlaybookError.self) { try DesignProfile.parse(text, path: "p.md") }
        #expect(
            error
                == .invalidProfile(
                    path: "p.md",
                    issues: [
                        ValidationIssue(path: "/tendencies/0/minimum", problem: "is 1.5; a ratio's target lies in 0…1")
                    ]))
    }

    // MARK: - Helpers

    private func jsonObject(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    /// The 1-based line of `text`'s `occurrence`th line that is exactly `line`.
    private func lineNumber(of line: String, in text: String, occurrence: Int = 1) -> Int {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let matches = lines.indices.filter { lines[$0] == line }
        return matches[occurrence - 1] + 1
    }
}

extension PlaybookError {
    fileprivate var message: String {
        switch self {
        case .frontMatter(_, _, let message), .invalidEntry(_, _, let message): message
        case .invalidProfile, .unreadable, .duplicateProfileID, .livingDesignerShipped, .personalProfileKind, .lint: ""
        }
    }

    fileprivate var line: Int? {
        switch self {
        case .frontMatter(_, let line, _), .invalidEntry(_, let line, _): line
        case .invalidProfile, .unreadable, .duplicateProfileID, .livingDesignerShipped, .personalProfileKind, .lint: nil
        }
    }

    fileprivate var issues: [ValidationIssue] {
        if case .invalidProfile(_, let issues) = self { return issues }
        return []
    }
}
