import Foundation

/// Scores extracted rooms against tape-measure ground truth.
///
/// Walls are matched to the truth by cyclic order: every rotation of the candidate's walls, in both directions, is
/// aligned with the truth's (a wall may go unmatched when the counts differ, at the cost of its length), and the
/// alignment with the smallest total wall-length error wins. Only when several alignments come within `tieTolerance`
/// of that smallest error, as a rectangle's do, is the one whose openings match best chosen: matched openings' offset
/// and width errors plus 1 m for each unmatched opening. A door on the wrong wall is therefore reported as misplaced
/// rather than turning the match. Openings are matched on each matched wall pair by kind (a door, closet door and
/// passage may stand in for one another, at a cost) and nearest offset.
public enum CaptureComparison {
    /// Alignments whose total wall-length errors differ by less than this are told apart by their openings.
    public static let tieTolerance = 0.01

    /// The smallest difference in mean absolute wall error that `recommendation` acts on.
    public static let recommendationThreshold = 0.005

    public static func compare(
        truth: GroundTruth,
        candidates: [(label: String, room: Room, log: ExtractionLog)]
    ) -> ComparisonResult {
        ComparisonResult(
            truth: truth,
            candidates: candidates.map { compare(truth: truth, label: $0.label, room: $0.room, log: $0.log) })
    }

    /// `meters` as signed inches and sixteenths, rounded to the nearest sixteenth: `+1 3/16 in`, `−5/16 in`, `0 in`.
    public static func sixteenths(_ meters: Double) -> String {
        let count = Int((abs(meters) / Length.metersPerInch * 16).rounded())
        guard count > 0 else { return "0 in" }
        let sign = meters < 0 ? "−" : "+"
        let whole = count / 16
        let remainder = count % 16
        let text =
            switch (whole, remainder) {
            case (0, _): "\(remainder)/16"
            case (_, 0): "\(whole)"
            default: "\(whole) \(remainder)/16"
            }
        return "\(sign)\(text) in"
    }

    /// `meters` as signed millimeters to one decimal, `+3.2 mm` or `−0.4 mm`.
    public static func millimeters(_ meters: Double) -> String {
        let text = String(format: "%.1f mm", abs(meters) * 1000)
        if text == "0.0 mm" { return text }
        return (meters < 0 ? "−" : "+") + text
    }

    // MARK: Matching

    /// One candidate wall as seen walking the candidate in a chosen direction.
    private struct DirectedWall {
        var wall: Wall
        var reversed: Bool
    }

    private static func compare(truth: GroundTruth, label: String, room: Room, log: ExtractionLog)
        -> CaptureCandidateComparison
    {
        let count = room.walls.count
        var options:
            [(wallCost: Double, openingCost: Double, reversed: Bool, pairs: [(truth: Int, candidate: DirectedWall?)])] =
                []
        for reversed in [false, true] {
            let ordered = reversed ? Array(room.walls.reversed()) : room.walls
            for rotation in 0..<max(count, 1) {
                let sequence = (0..<count).map {
                    DirectedWall(wall: ordered[(rotation + $0) % count], reversed: reversed)
                }
                let (wallCost, pairs) = align(truth.walls, sequence)
                let openingCost = openingMatches(truth: truth, room: room, pairs: pairs).cost
                options.append((wallCost, openingCost, reversed, pairs))
            }
        }
        // Wall length decides; openings only break ties between assignments within `tieTolerance` of the best.
        let bestWallCost = options.map(\.wallCost).min() ?? 0
        let best = options.filter { $0.wallCost <= bestWallCost + tieTolerance }.min {
            ($0.openingCost, $0.wallCost) < ($1.openingCost, $1.wallCost)
        }
        let pairs = best?.pairs ?? truth.walls.indices.map { ($0, nil) }
        let matchedIDs = Set(pairs.compactMap { $0.candidate?.wall.id })

        let walls = pairs.map { pair -> CaptureCandidateComparison.WallMatch in
            let truthWall = truth.walls[pair.truth]
            return CaptureCandidateComparison.WallMatch(
                truthLabel: truthWall.label, truthLength: truthWall.length, candidateWallID: pair.candidate?.wall.id,
                candidateLength: pair.candidate?.wall.length,
                error: pair.candidate.map { $0.wall.length - truthWall.length })
        }
        let openings = openingMatches(truth: truth, room: room, pairs: pairs)
        let usedOpenings = Set(openings.matches.compactMap(\.candidateOpeningID))

        return CaptureCandidateComparison(
            label: label, isReversed: best?.reversed ?? false, walls: walls, openings: openings.matches,
            ceilingError: truth.ceilingHeight.map { room.ceilingHeight - $0 },
            unmatchedCandidateWalls: room.walls.map(\.id).filter { !matchedIDs.contains($0) },
            unmatchedCandidateOpenings: room.openings.map(\.id).filter { !usedOpenings.contains($0) },
            warningCount: log.warnings.count, isComplete: log.isComplete)
    }

    /// Aligns the truth's walls with a candidate wall sequence in order, allowing either side to skip a wall at the
    /// cost of its length; a match costs the length difference.
    private static func align(
        _ truth: [GroundTruth.WallTruth],
        _ candidate: [DirectedWall]
    ) -> (cost: Double, pairs: [(truth: Int, candidate: DirectedWall?)]) {
        let n = truth.count
        let m = candidate.count
        var cost = Array(repeating: Array(repeating: Double.infinity, count: m + 1), count: n + 1)
        cost[0][0] = 0
        for i in 0...n {
            for j in 0...m {
                if i > 0 { cost[i][j] = min(cost[i][j], cost[i - 1][j] + truth[i - 1].length) }
                if j > 0 { cost[i][j] = min(cost[i][j], cost[i][j - 1] + candidate[j - 1].wall.length) }
                if i > 0 && j > 0 {
                    let match = abs(truth[i - 1].length - candidate[j - 1].wall.length)
                    cost[i][j] = min(cost[i][j], cost[i - 1][j - 1] + match)
                }
            }
        }
        var pairs: [(truth: Int, candidate: DirectedWall?)] = []
        var i = n
        var j = m
        while i > 0 || j > 0 {
            if i > 0 && j > 0
                && abs(
                    cost[i][j] - cost[i - 1][j - 1] - abs(truth[i - 1].length - candidate[j - 1].wall.length)) < 1e-12
            {
                pairs.append((i - 1, candidate[j - 1]))
                i -= 1
                j -= 1
            } else if i > 0 && abs(cost[i][j] - cost[i - 1][j] - truth[i - 1].length) < 1e-12 {
                pairs.append((i - 1, nil))
                i -= 1
            } else {
                j -= 1
            }
        }
        return (cost[n][m], pairs.reversed())
    }

    private static func isDoorway(_ kind: Opening.Kind) -> Bool {
        kind != .window
    }

    /// Matches openings on each matched wall pair, greedily by cost, and totals the cost of the result.
    private static func openingMatches(
        truth: GroundTruth,
        room: Room,
        pairs: [(truth: Int, candidate: DirectedWall?)]
    ) -> (matches: [CaptureCandidateComparison.OpeningMatch], cost: Double) {
        var matches: [CaptureCandidateComparison.OpeningMatch] = []
        var cost = 0.0
        for pair in pairs {
            let truthWall = truth.walls[pair.truth]
            let truthOpenings = truth.openings.filter { $0.wallLabel == truthWall.label }
            guard let directed = pair.candidate else {
                for opening in truthOpenings {
                    matches.append(.init(truthLabel: opening.label, kind: opening.kind))
                    cost += 1
                }
                continue
            }
            let wall = directed.wall
            let candidates = room.openings.filter { $0.wallID == wall.id }.map { opening -> (Opening, Double) in
                let offset = directed.reversed ? wall.length - opening.offset - opening.width : opening.offset
                return (opening, offset)
            }
            var options: [(truth: Int, candidate: Int, cost: Double)] = []
            for (t, opening) in truthOpenings.enumerated() {
                for (c, candidate) in candidates.enumerated() {
                    let sameKind = candidate.0.kind == opening.kind
                    guard sameKind || (isDoorway(candidate.0.kind) && isDoorway(opening.kind)) else { continue }
                    options.append((t, c, abs(candidate.1 - opening.offsetFromWallStart) + (sameKind ? 0 : 0.5)))
                }
            }
            options.sort { $0.cost < $1.cost }
            var usedTruth = Set<Int>()
            var usedCandidate = Set<Int>()
            var matched: [Int: CaptureCandidateComparison.OpeningMatch] = [:]
            for option in options where !usedTruth.contains(option.truth) && !usedCandidate.contains(option.candidate) {
                usedTruth.insert(option.truth)
                usedCandidate.insert(option.candidate)
                let opening = truthOpenings[option.truth]
                let (candidate, offset) = candidates[option.candidate]
                let offsetError = offset - opening.offsetFromWallStart
                let widthError = candidate.width - opening.width
                matched[option.truth] = .init(
                    truthLabel: opening.label, kind: opening.kind, candidateOpeningID: candidate.id,
                    offsetError: offsetError, widthError: widthError)
                cost += abs(offsetError) + abs(widthError)
            }
            for (t, opening) in truthOpenings.enumerated() {
                if let match = matched[t] {
                    matches.append(match)
                } else {
                    matches.append(.init(truthLabel: opening.label, kind: opening.kind))
                    cost += 1
                }
            }
        }
        // Keep the truth's own order.
        let order = Dictionary(uniqueKeysWithValues: truth.openings.enumerated().map { ($1.label, $0) })
        matches.sort { (order[$0.truthLabel] ?? 0) < (order[$1.truthLabel] ?? 0) }
        return (matches, cost)
    }
}

/// How one extracted room compares with the ground truth.
public struct CaptureCandidateComparison: Sendable {
    public struct WallMatch: Sendable, Equatable {
        public var truthLabel: String
        public var truthLength: Double
        public var candidateWallID: String?
        public var candidateLength: Double?
        /// Candidate minus truth, in meters; `nil` when unmatched.
        public var error: Double?
    }

    public struct OpeningMatch: Sendable, Equatable {
        public var truthLabel: String
        public var kind: Opening.Kind
        public var candidateOpeningID: String?
        /// Candidate minus truth, in meters; `nil` when unmatched.
        public var offsetError: Double?
        public var widthError: Double?

        init(
            truthLabel: String,
            kind: Opening.Kind,
            candidateOpeningID: String? = nil,
            offsetError: Double? = nil,
            widthError: Double? = nil
        ) {
            self.truthLabel = truthLabel
            self.kind = kind
            self.candidateOpeningID = candidateOpeningID
            self.offsetError = offsetError
            self.widthError = widthError
        }
    }

    /// Mean and maximum of absolute errors; both zero when `count` is zero.
    public struct ErrorSummary: Sendable, Equatable {
        public var count: Int
        public var mean: Double
        public var maximum: Double

        init(_ errors: [Double]) {
            count = errors.count
            mean = errors.isEmpty ? 0 : errors.map(abs).reduce(0, +) / Double(errors.count)
            maximum = errors.map(abs).max() ?? 0
        }
    }

    public var label: String
    /// Whether the candidate's walls matched the truth walked the other way round.
    public var isReversed: Bool
    /// One per truth wall, in the truth's order.
    public var walls: [WallMatch]
    /// One per truth opening, in the truth's order.
    public var openings: [OpeningMatch]
    /// Candidate minus truth; `nil` when the truth has no ceiling height.
    public var ceilingError: Double?
    public var unmatchedCandidateWalls: [String]
    public var unmatchedCandidateOpenings: [String]
    public var warningCount: Int
    public var isComplete: Bool

    public var unmatchedTruthWalls: [String] {
        walls.filter { $0.candidateWallID == nil }.map(\.truthLabel)
    }

    public var unmatchedTruthOpenings: [String] {
        openings.filter { $0.candidateOpeningID == nil }.map(\.truthLabel)
    }

    public var wallErrors: ErrorSummary { ErrorSummary(walls.compactMap(\.error)) }
    public var offsetErrors: ErrorSummary { ErrorSummary(openings.compactMap(\.offsetError)) }
    public var widthErrors: ErrorSummary { ErrorSummary(openings.compactMap(\.widthError)) }

    var hasUnmatchedWalls: Bool {
        !unmatchedTruthWalls.isEmpty || !unmatchedCandidateWalls.isEmpty
    }
}

/// Every candidate compared with the truth, as a report and a recommendation.
public struct ComparisonResult: Sendable {
    public var truth: GroundTruth
    public var candidates: [CaptureCandidateComparison]

    /// Names the candidate with the smallest mean absolute wall error when it beats the next by more than 5 mm and no
    /// candidate has unmatched walls; otherwise says what prevents a call. Either way, it ends with a warning for each
    /// candidate that matched the truth only walked the other way round: a mirrored extraction has the same wall
    /// lengths in reverse order, so it scores perfectly on them.
    public var recommendation: String {
        let reversed = candidates.filter(\.isReversed).map(\.label)
        guard !reversed.isEmpty else { return verdict }
        return verdict + " Warning: \(reversed.joined(separator: " and ")) matched the truth only walked the other "
            + "way round, which a mirrored extraction would also do and still score well on wall lengths. Check that "
            + "the worksheet's walls run with the wall on your right, then look at the room before trusting "
            + "\(reversed.count == 1 ? "it" : "them")."
    }

    /// The recommendation without the reversed-direction warnings.
    private var verdict: String {
        guard candidates.count >= 2 else {
            return candidates.isEmpty
                ? "No recommendation: there are no candidates."
                : "No recommendation: only one candidate (\(candidates[0].label)), so there is nothing to compare."
        }
        let blocked = candidates.filter(\.hasUnmatchedWalls)
        if !blocked.isEmpty {
            let reasons = blocked.map { candidate in
                let truth = candidate.unmatchedTruthWalls.count
                let extra = candidate.unmatchedCandidateWalls.count
                return
                    "\(candidate.label) has \(truth) unmatched truth wall(s) and \(extra) unmatched extracted wall(s)"
            }
            return "No recommendation: \(reasons.joined(separator: "; ")). Fix the capture or the worksheet first."
        }
        let ranked = candidates.sorted { $0.wallErrors.mean < $1.wallErrors.mean }
        let best = ranked[0]
        let next = ranked[1]
        let difference = next.wallErrors.mean - best.wallErrors.mean
        let describe = { (candidate: CaptureCandidateComparison) in
            "\(candidate.label) \(String(format: "%.1f", candidate.wallErrors.mean * 1000)) mm"
        }
        guard difference > CaptureComparison.recommendationThreshold else {
            return "No recommendation: the mean absolute wall errors (\(ranked.map(describe).joined(separator: ", "))) "
                + "differ by \(String(format: "%.1f", difference * 1000)) mm, within 5 mm."
        }
        return "Recommend \(best.label): its mean absolute wall error is "
            + "\(String(format: "%.1f", best.wallErrors.mean * 1000)) mm, "
            + "\(String(format: "%.1f", difference * 1000)) mm less than \(describe(next))."
    }

    /// The whole comparison as Markdown, errors in millimeters and in sixteenths of an inch.
    public var markdown: String {
        func both(_ meters: Double?) -> String {
            guard let meters else { return "—" }
            return "\(CaptureComparison.millimeters(meters)) (\(CaptureComparison.sixteenths(meters)))"
        }
        func unsigned(_ summary: CaptureCandidateComparison.ErrorSummary, _ value: Double) -> String {
            summary.count == 0 ? "—" : String(format: "%.1f mm", value * 1000)
        }
        var lines: [String] = []
        lines.append("# Capture comparison: \(truth.roomName)")
        lines.append("")
        let ceiling = truth.ceilingHeight.map { String(format: "%.3f m", $0) } ?? "not measured"
        lines.append("Ground truth: \(truth.walls.count) walls, \(truth.openings.count) openings, ceiling \(ceiling).")
        lines.append("")
        lines.append("## Summary")
        lines.append("")
        lines.append(
            "| Candidate | Walls matched | Mean wall error | Max wall error | Mean offset error | Max offset error | "
                + "Mean width error | Max width error | Ceiling error | Warnings | Complete |")
        lines.append("|---|---|---|---|---|---|---|---|---|---|---|")
        for candidate in candidates {
            let matched = candidate.walls.filter { $0.candidateWallID != nil }.count
            let cells = [
                candidate.label, "\(matched)/\(truth.walls.count)",
                unsigned(candidate.wallErrors, candidate.wallErrors.mean),
                unsigned(candidate.wallErrors, candidate.wallErrors.maximum),
                unsigned(candidate.offsetErrors, candidate.offsetErrors.mean),
                unsigned(candidate.offsetErrors, candidate.offsetErrors.maximum),
                unsigned(candidate.widthErrors, candidate.widthErrors.mean),
                unsigned(candidate.widthErrors, candidate.widthErrors.maximum),
                both(candidate.ceilingError), "\(candidate.warningCount)", candidate.isComplete ? "yes" : "no",
            ]
            lines.append("| " + cells.joined(separator: " | ") + " |")
        }
        lines.append("")
        lines.append("## Recommendation")
        lines.append("")
        lines.append(recommendation)

        for candidate in candidates {
            lines.append("")
            lines.append("## \(candidate.label)")
            lines.append("")
            lines.append(
                candidate.isReversed
                    ? "The extracted walls matched the truth walked the other way round."
                    : "The extracted walls matched the truth in the same direction.")
            lines.append("")
            lines.append("| Truth wall | Truth length | Extracted wall | Extracted length | Error |")
            lines.append("|---|---|---|---|---|")
            for wall in candidate.walls {
                let cells = [
                    wall.truthLabel, String(format: "%.3f m", wall.truthLength), wall.candidateWallID ?? "unmatched",
                    wall.candidateLength.map { String(format: "%.3f m", $0) } ?? "—", both(wall.error),
                ]
                lines.append("| " + cells.joined(separator: " | ") + " |")
            }
            if !candidate.openings.isEmpty {
                lines.append("")
                lines.append("| Truth opening | Kind | Extracted opening | Offset error | Width error |")
                lines.append("|---|---|---|---|---|")
                for opening in candidate.openings {
                    let cells = [
                        opening.truthLabel, opening.kind.rawValue, opening.candidateOpeningID ?? "unmatched",
                        both(opening.offsetError), both(opening.widthError),
                    ]
                    lines.append("| " + cells.joined(separator: " | ") + " |")
                }
            }
            let unmatched = [
                ("truth wall", candidate.unmatchedTruthWalls), ("extracted wall", candidate.unmatchedCandidateWalls),
                ("truth opening", candidate.unmatchedTruthOpenings),
                ("extracted opening", candidate.unmatchedCandidateOpenings),
            ].filter { !$0.1.isEmpty }
            if !unmatched.isEmpty {
                lines.append("")
                for (what, items) in unmatched {
                    lines.append("- \(items.count) unmatched \(what)(s): \(items.joined(separator: ", "))")
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
