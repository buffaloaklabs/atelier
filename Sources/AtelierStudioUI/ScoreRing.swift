#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// The score ring (decision 412): the track, then passing, soft and hard segments clockwise from 12 o'clock with
    /// butt caps, as `ScoreRingGeometry` lays them out; one accessibility element that reads the counts.
    struct ScoreRing: View {
        let counts: FindingCounts
        let diameter: Double
        let lineWidth: Double

        @Environment(\.studioColors) private var colors

        var body: some View {
            let geometry = ScoreRingGeometry(counts: counts, diameter: diameter, lineWidth: lineWidth)
            ZStack {
                Circle()
                    .stroke(colors.ringTrack, lineWidth: lineWidth)
                    .padding(lineWidth / 2)
                ForEach(Array(geometry.segments.enumerated()), id: \.offset) { _, segment in
                    Circle()
                        .trim(from: segment.start, to: segment.end)
                        .stroke(color(segment.kind), style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                        .padding(lineWidth / 2)
                }
            }
            .frame(width: diameter, height: diameter)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ScoreRing.label(counts))
        }

        private func color(_ kind: ScoreRingGeometry.Kind) -> Color {
            switch kind {
            case .pass: colors.ringPass
            case .soft: colors.ringSoft
            case .hard: colors.ringHard
            }
        }

        /// "64 passing, 1 soft warning, 1 hard failure, 2 ignored", zero kinds left out; "No findings" with none. An
        /// ignored finding is in the label alone, and in no segment (decision 1414).
        static func label(_ counts: FindingCounts) -> String {
            var parts: [String] = []
            if counts.passing > 0 { parts.append("\(counts.passing) passing") }
            if counts.soft > 0 { parts.append("\(counts.soft) soft warning\(counts.soft == 1 ? "" : "s")") }
            if counts.hard > 0 { parts.append("\(counts.hard) hard failure\(counts.hard == 1 ? "" : "s")") }
            if let ignored = IgnoredFindingText.ringLine(count: counts.ignored) { parts.append(ignored) }
            return parts.isEmpty ? "No findings" : parts.joined(separator: ", ")
        }
    }
#endif
