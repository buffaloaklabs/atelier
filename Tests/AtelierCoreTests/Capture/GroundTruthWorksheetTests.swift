import Foundation
import Testing

@testable import AtelierCore

struct GroundTruthWorksheetTests {
    @Test func worksheetParsesFeetAndInches() throws {
        #expect(isClose(try #require(GroundTruthWorksheet.length(#"12' 6 1/2""#)), 3.8227, within: 1e-4))
        #expect(isClose(try #require(GroundTruthWorksheet.length(#"12'6-1/2""#)), 3.8227, within: 1e-4))
        #expect(isClose(try #require(GroundTruthWorksheet.length("12′ 6½″")), 3.8227, within: 1e-4))
        #expect(isClose(try #require(GroundTruthWorksheet.length(#"8'"#)), 2.4384, within: 1e-9))
        #expect(isClose(try #require(GroundTruthWorksheet.length(#"3/16""#)), 0.0254 * 3 / 16, within: 1e-12))
        #expect(isClose(try #require(GroundTruthWorksheet.length(#"35 13/16""#)), 0.9096, within: 1e-4))
        #expect(isClose(try #require(GroundTruthWorksheet.length("2.44 m")), 2.44, within: 1e-12))
        #expect(GroundTruthWorksheet.length("twelve feet") == nil)
        #expect(GroundTruthWorksheet.length(#"12' 6 1/0""#) == nil)
        #expect(GroundTruthWorksheet.length("12") == nil)

        let worksheet = """
            # Living room, measured 2026-09-30. Walls counterclockwise from above, starting at the front door's wall.
            room: Living room
            ceiling: 8' 0 1/16"
            wall A: 14' 0 1/8"
            wall B: 16' 0 1/8"
            wall C: 14' 0 1/8"
            wall D: 16' 0 1/8"
            opening front door: door on A at 11 13/16" width 35 13/16" sill 0" height 6' 8"
            opening window: window on B at 4' 11" width 3' 11 1/4"
            notes: Tape measure, one person.
            """
        let truth = try GroundTruthWorksheet.parse(worksheet)
        #expect(truth.roomName == "Living room")
        #expect(isClose(truth.ceilingHeight ?? 0, 2.4400, within: 1e-3))
        #expect(truth.walls.map(\.label) == ["A", "B", "C", "D"])
        #expect(isClose(truth.walls[0].length, 4.2703, within: 1e-4))
        #expect(truth.openings.count == 2)
        let door = truth.openings[0]
        #expect(door.label == "front door" && door.kind == .door && door.wallLabel == "A")
        #expect(isClose(door.offsetFromWallStart, 0.3000, within: 1e-4))
        #expect(isClose(door.width, 0.9096, within: 1e-4))
        #expect(door.sillHeight == 0)
        #expect(isClose(door.height ?? 0, 2.032, within: 1e-9))
        #expect(truth.openings[1].sillHeight == nil && truth.openings[1].height == nil)
        #expect(truth.notes == "Tape measure, one person.")
    }

    @Test func worksheetErrorsNameTheLine() {
        let worksheet = """
            room: Living room
            wall A: 14'
            wall B: 16'
            wall C: 14'
            opening door: door on Z at 1' width 3'
            """
        #expect {
            try GroundTruthWorksheet.parse(worksheet)
        } throws: { error in
            let text = String(describing: error)
            return text.contains("line 5") && text.contains("Z")
        }
        #expect(throws: GroundTruthWorksheet.ParseError.self) { try GroundTruthWorksheet.parse("wall A: long") }
        #expect(throws: GroundTruthWorksheet.ParseError.self) {
            try GroundTruthWorksheet.parse("room: R\nwall A: 1'\nwall B: 1'")
        }
    }

    /// The worksheet the runbook asks for, typed plainly.
    private static let plainWorksheet = """
        room: Office
        ceiling: 8' 0"
        wall A: 10' 0"
        wall B: 11' 6 1/2"
        wall C: 10' 0"
        wall D: 11' 6 1/2"
        opening door: door on A at 8" width 2' 8" sill 0" height 6' 8"
        """

    @Test func worksheetAcceptsCurlyQuotesFromTextEdit() throws {
        let curly = Self.plainWorksheet
            .replacingOccurrences(of: "'", with: "\u{2019}")
            .replacingOccurrences(of: "\"", with: "\u{201D}")
        let alsoOpening = curly.replacingOccurrences(of: "8\u{201D} width", with: "8\u{201C} width")
            .replacingOccurrences(of: "10\u{2019} 0", with: "10\u{2018} 0")
        let expected = try GroundTruthWorksheet.parse(Self.plainWorksheet)
        #expect(try GroundTruthWorksheet.parse(curly) == expected)
        #expect(try GroundTruthWorksheet.parse(alsoOpening) == expected)
        #expect(isClose(try #require(GroundTruthWorksheet.length("12\u{2019} 6 1/2\u{201D}")), 3.8227, within: 1e-4))
    }

    @Test func worksheetToleratesByteOrderMarkLineEndingsTabsAndTrailingSpaces() throws {
        let expected = try GroundTruthWorksheet.parse(Self.plainWorksheet)
        let variants = [
            "\u{FEFF}" + Self.plainWorksheet,
            Self.plainWorksheet.replacingOccurrences(of: "\n", with: "\r\n"),
            Self.plainWorksheet.replacingOccurrences(of: ": ", with: ":\t").replacingOccurrences(
                of: "wall ", with: "wall\t"),
            Self.plainWorksheet.replacingOccurrences(of: "\n", with: "  \t\n"),
            Self.plainWorksheet.replacingOccurrences(of: " ", with: "\u{00A0}"),
        ]
        for (index, variant) in variants.enumerated() {
            #expect(try GroundTruthWorksheet.parse(variant) == expected, "variant \(index)")
        }
    }

    @Test func worksheetSavedAsRichTextSaysHowToFixIt() throws {
        let rich = #"{\rtf1\ansi\ansicpg1252\cocoartf2822"# + "\n" + Self.plainWorksheet
        #expect {
            try GroundTruthWorksheet.parse(rich)
        } throws: { error in
            guard let error = error as? GroundTruthWorksheet.ParseError else { return false }
            return error.line == 0 && error.message.contains("rich text") && error.message.contains("Make Plain Text")
        }
    }

    @Test func worksheetWithWindowsLineEndingsReportsTheRightLine() throws {
        let broken = Self.plainWorksheet.replacingOccurrences(of: "wall B: 11' 6 1/2\"", with: "wall B: eleven feet")
            .replacingOccurrences(of: "\n", with: "\r\n")
        #expect {
            try GroundTruthWorksheet.parse(broken)
        } throws: { error in
            (error as? GroundTruthWorksheet.ParseError)?.line == 4
        }
    }
}
