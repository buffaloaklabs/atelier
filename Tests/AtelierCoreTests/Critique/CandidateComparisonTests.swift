import Foundation
import Testing

@testable import AtelierCore

/// The comparison table a critic reads (`CandidateComparison`): one line per candidate, in Core's own numbers.
struct CandidateComparisonTests {
    /// `living-rect/good` with no profile, and `everything-on-one-side` under a profile that defers `balance`.
    private func rows() throws -> [CandidateComparison.Row] {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let good = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let oneSide = try fixtureCatalog.layout(room: "living-rect", variant: "everything-on-one-side")
        let profile = DeferralTests.symmetryTarget
        return [
            CandidateComparison.Row(
                id: "candidate-a", profileTitle: nil,
                report: RuleCatalog.standard.evaluate(prepared: room, layout: good),
                fit: ProfileFit.measure(good, in: room, profile: nil), itemCount: good.items.count),
            CandidateComparison.Row(
                id: "candidate-b", profileTitle: profile.title,
                report: RuleCatalog.standard.evaluate(prepared: room, layout: oneSide, profile: profile),
                fit: ProfileFit.measure(oneSide, in: room, profile: profile), itemCount: oneSide.items.count),
        ]
    }

    /// The table's line for `id`.
    private func line(_ table: String, _ id: String) throws -> String {
        try #require(table.split(separator: "\n").map(String.init).first { $0.hasPrefix(id + " ") })
    }

    /// Every decimal number in `text`, as written.
    private func numbers(in text: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: #"\d+(\.\d+)?%?"#)
        let range = NSRange(text.startIndex..., in: text)
        return pattern.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    @Test func theTableIsCoreNumbersOnly() throws {
        let rows = try rows()
        let table = CandidateComparison.table(rows)
        for row in rows {
            let text = try line(table, row.id)
            // The ID itself carries no number here, so every number in the line is one of the row's own, formatted.
            var expected = [
                String(format: "%.2f", row.report.softScore),
                String(format: "%.2f", row.report.softScoreWithoutDeferrals ?? row.report.softScore),
                String(row.itemCount),
            ]
            if let share = row.fit.share { expected.append("\(Int((share * 100).rounded()))%") }
            let soft = row.report.summaries.filter { $0.severity != .hard && $0.score != nil }
            let lowest = soft.enumerated().sorted { first, second in
                first.element.score! != second.element.score!
                    ? first.element.score! < second.element.score! : first.offset < second.offset
            }.prefix(3).map(\.element)
            for summary in lowest {
                #expect(text.contains("\(summary.ruleID) \(String(format: "%.2f", summary.score!))"), "\(text)")
                expected.append(String(format: "%.2f", summary.score!))
            }
            for number in numbers(in: text) {
                #expect(expected.contains(number), "\(number) in \(text) is not one of the row's numbers")
            }
            #expect(text.contains(row.report.isValid ? " valid " : " INVALID "), "\(text)")
            #expect(text.contains(row.profileTitle ?? "none"), "\(text)")
        }
        // A share with nothing targeted reads as a dash, never as a number.
        #expect(try line(table, "candidate-a").contains("  -  "))
    }

    @Test func linesStayShort() throws {
        var rows = try rows()
        // The longest the table promises to fit: an ID of `maximumIDLength`, a long title, and every row deferring.
        rows[0].id = String(String(repeating: "very-long-candidate-name-", count: 4).prefix(60))
        rows[0].profileTitle = String(repeating: "A Very Long Profile Title ", count: 4)
        rows[1].profileTitle = rows[0].profileTitle
        rows[0].report = rows[1].report
        let table = CandidateComparison.table(rows)
        for line in table.split(separator: "\n") {
            #expect(line.count <= CandidateComparison.maximumLineLength, "\(line.count): \(line)")
        }
        #expect(CandidateComparison.maximumLineLength == 160)
        #expect(CandidateComparison.maximumIDLength == 60)
        // The ID is never cut.
        #expect(table.contains("\n" + rows[0].id + "  "))
        // The header names the columns.
        #expect(table.hasPrefix("candidate"))
    }

    @Test func deferralsAreNamed() throws {
        let rows = try rows()
        let table = CandidateComparison.table(rows)
        let deferred = try #require(rows[1].report.deferrals)
        #expect(!deferred.isEmpty)
        let columns = try line(table, "candidate-b").components(separatedBy: "  ")
        #expect(columns.count == 9, "\(columns)")
        let named = columns[7].components(separatedBy: ", ")
        #expect(named == deferred.map(\.ruleID.rawValue).reduce(into: []) { if !$0.contains($1) { $0.append($1) } })
        // No profile, nothing deferred.
        #expect(try line(table, "candidate-a").hasSuffix("  -  \(rows[0].itemCount)"))
    }

    /// A layout no critic chose encodes as before; one a critic chose carries the note, which the schema accepts.
    @Test func aCritiqueNoteIsOptionalOnTheLayout() throws {
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let plain = String(decoding: try ContractCoding.encoder.encode(layout), as: UTF8.self)
        #expect(!plain.contains("critique"))
        layout.provenance.critique = CritiqueNote(
            model: "scripted", rounds: 2, rationale: "The most open floor.", revised: true)
        let data = try ContractCoding.encoder.encode(layout)
        #expect(try ContractCoding.decoder.decode(Layout.self, from: data) == layout)
        #expect(
            JSONSchemaValidator.validate(data, against: Layout.jsonSchema, definitions: ContractSchemas.definitions)
                == [])
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var provenance = try #require(object["provenance"] as? [String: Any])
        provenance["critique"] = ["model": "scripted", "rounds": 2, "rationale": "x"]
        object["provenance"] = provenance
        let missing = JSONSchemaValidator.validate(
            try JSONSerialization.data(withJSONObject: object), against: Layout.jsonSchema,
            definitions: ContractSchemas.definitions)
        #expect(!missing.isEmpty)
    }

    /// Every ID is printed in full, however long, since the critic answers with it; the title gives way first.
    @Test func idsArePrintedInFull() throws {
        var rows = try rows()
        let ids = ["classical-symmetry", "mid-century-modern", "eclectic-bohemian", String(repeating: "x", count: 80)]
        rows = ids.map { id in
            var row = rows[1]
            row.id = id
            row.profileTitle = "A Profile Title Long Enough To Need Cutting"
            return row
        }
        let lines = CandidateComparison.table(rows).split(separator: "\n").map(String.init)
        for id in ids {
            #expect(lines.contains { $0.hasPrefix(id + "  ") }, "\(id)")
        }
        for line in lines.dropLast() {
            #expect(line.count <= CandidateComparison.maximumLineLength, "\(line.count): \(line)")
        }
    }

    /// `layout` as candidate `id`, evaluated as it stands with no profile.
    private func row(_ id: String, _ room: PreparedRoom, _ layout: Layout) -> CandidateComparison.Row {
        CandidateComparison.Row(
            id: id, profileTitle: nil, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
            fit: ProfileFit.measure(layout, in: room, profile: nil), itemCount: layout.items.count)
    }

    /// With nothing ignored the table is the header and one line per row, as it was before ignores existed; the same
    /// when an ignore matches nothing.
    @Test func aTableWithoutIgnoresIsUnchanged() throws {
        let plain = try rows()
        let expected = ([CandidateComparison.header] + plain.map(CandidateComparison.line)).map { $0 + "\n" }.joined()
        #expect(CandidateComparison.table(plain) == expected)
        #expect(plain.flatMap(CandidateComparison.acceptedLines).isEmpty)

        let (room, ignored, _) = try IgnoredReportTests.ignoredSwing()
        var dormant = ignored
        let chair = try #require(dormant.items.firstIndex { $0.id == "armchair-1" })
        dormant.items[chair].position.z += 0.5
        #expect(
            CandidateComparison.table([row("a", room, dormant)])
                == CandidateComparison.table([row("a", room, dormant.withoutIgnoredFindings())]))
    }

    @Test func anAcceptedFindingIsListedUnderTheTable() throws {
        let (room, layout, _) = try IgnoredReportTests.ignoredSwing()
        let accepted = row("a", room, layout)
        let other = row("b", room, layout.withoutIgnoredFindings())
        let table = CandidateComparison.table([accepted, other])
        #expect(
            table == """
                \(CandidateComparison.header)
                \(CandidateComparison.line(accepted))
                \(CandidateComparison.line(other))

                a: The owner accepted: Door swing clear on door-1

                """)
        #expect(CandidateComparison.line(accepted).contains("  valid  "))
        #expect(CandidateComparison.line(other).contains("  INVALID  "))
    }

    /// A finding with no subject is the layout's, and one that came back worse is not accepted.
    @Test func acceptedLinesNameTheLayoutAndLeaveOutAWorseFinding() throws {
        let (room, plain) = try IgnoredReportTests.livingRect("no-lamps")
        var layout = plain
        layout.ignoredFindings = [try IgnoredReportTests.ignore("lightingLayers", in: room, plain)]
        let name = RuleCatalog.displayName(of: "lightingLayers")
        #expect(
            CandidateComparison.acceptedLines(row("a", room, layout))
                == ["a: The owner accepted: \(name) for the layout"])

        let (swingRoom, ignored, _) = try IgnoredReportTests.ignoredSwing()
        var swing = ignored
        let chair = try #require(swing.items.firstIndex { $0.id == "armchair-1" })
        swing.items[chair].position.z -= 0.08
        let worse = row("a", swingRoom, swing)
        #expect(worse.report.ignores?.map(\.outcome) == [.worse])
        #expect(CandidateComparison.acceptedLines(worse).isEmpty)
    }
}
