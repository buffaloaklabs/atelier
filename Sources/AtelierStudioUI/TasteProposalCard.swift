#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// One proposed target in Settings' Taste tab (decision 1250): the readings behind it, the range in words, how far the
    /// disliked layouts bear it out, and Accept and Decline.
    struct TasteProposalCard: View {
        let proposal: TasteProposal
        let canAccept: Bool
        let canDecline: Bool
        let accept: () -> Void
        let decline: () -> Void

        @Environment(\.studioColors) private var colors

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(proposal.measure.displayName).font(.headline)
                    Spacer()
                    Text(TasteText.range(proposal.proposed)).monospacedDigit()
                }
                TasteMarks(proposal: proposal)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(lines, id: \.self) { Text($0) }
                }
                .font(.callout).foregroundStyle(colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                if proposal.currentIsHandWritten, let current = proposal.current {
                    Text(TasteText.yourProfileSays(current)).font(.callout.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button("Decline", action: decline).disabled(!canDecline)
                        .accessibilityLabel("Decline \(proposal.measure.displayName)")
                    Button("Accept", action: accept).disabled(!canAccept)
                        .accessibilityLabel("Accept \(proposal.measure.displayName)")
                }
            }
            .padding(.vertical, 4)
        }

        private var lines: [String] {
            var lines = [
                TasteText.strengthLine(proposal.strength, disliked: proposal.disliked.count),
                TasteText.roomTypesLine(proposal.roomTypes),
            ]
            if let edits = proposal.handEdits {
                lines.append(TasteText.handEditLine(edits, measure: proposal.measure))
            }
            if !proposal.currentIsHandWritten, let current = proposal.current {
                lines.append(TasteText.replacesLine(current))
            }
            return lines
        }
    }

    /// The liked readings as filled marks over a line and the disliked ones as hollow marks under it, from the least
    /// reading to the greatest, with the proposed range shaded. VoiceOver reads it as one sentence.
    struct TasteMarks: View {
        let proposal: TasteProposal

        @Environment(\.studioColors) private var colors
        @Environment(\.studioAppearance) private var appearance

        private static let height = 58.0

        var body: some View {
            VStack(spacing: 2) {
                Canvas { context, size in draw(in: &context, size: size) }
                    .frame(height: Self.height)
                HStack {
                    Text(TasteText.reading(proposal.span.lowerBound, of: proposal.measure))
                    Spacer()
                    Text("● \(proposal.liked.count) liked   ○ \(proposal.disliked.count) disliked")
                    Spacer()
                    Text(TasteText.reading(proposal.span.upperBound, of: proposal.measure))
                }
                .font(.caption).foregroundStyle(colors.secondaryText).monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(TasteText.marksLine(proposal))
        }

        private func draw(in context: inout GraphicsContext, size: CGSize) {
            let scale = TasteMarksGeometry(span: proposal.span, width: size.width)
            let middle = size.height / 2
            let range = scale.range(of: proposal.proposed)
            let shaded = CGRect(
                x: range.lowerBound, y: 0, width: range.upperBound - range.lowerBound, height: size.height)
            context.fill(
                Path(shaded), with: .color(colors.accent.opacity(appearance.increasedContrast ? 0.3 : 0.16)))
            // The shading alone is faint, so each bound has a line of its own.
            for (bound, x) in [
                (proposal.proposed.minimum, range.lowerBound), (proposal.proposed.maximum, range.upperBound),
            ] where bound != nil {
                context.stroke(line(from: CGPoint(x: x, y: 0), to: CGPoint(x: x, y: size.height)), with: accent)
            }
            context.stroke(
                line(from: CGPoint(x: 0, y: middle), to: CGPoint(x: size.width, y: middle)),
                with: .color(colors.secondaryText))
            let radius = TasteMarksGeometry.radius
            for mark in scale.marks(proposal.liked) {
                let circle = circle(x: mark.x, y: middle - radius - 2 - mark.lift)
                context.fill(circle, with: accent)
                context.stroke(circle, with: .color(colors.card), lineWidth: 0.75)
            }
            for mark in scale.marks(proposal.disliked) {
                let circle = circle(x: mark.x, y: middle + radius + 2 + mark.lift)
                context.fill(circle, with: .color(colors.card))
                context.stroke(circle, with: .color(colors.text), lineWidth: 1.25)
            }
        }

        private var accent: GraphicsContext.Shading { .color(colors.accent) }

        private func line(from start: CGPoint, to end: CGPoint) -> Path {
            Path { path in
                path.move(to: start)
                path.addLine(to: end)
            }
        }

        private func circle(x: Double, y: Double) -> Path {
            let radius = TasteMarksGeometry.radius
            return Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
        }
    }

    /// Where each reading stands on a line `width` points long.
    struct TasteMarksGeometry {
        /// A mark's radius, in points.
        static let radius = 4.0
        /// How far a mark is lifted off the one before it at the same place, in points: its own height, so none hides
        /// another until a stack is higher than `highest`.
        static let step = 8.0
        /// The most a mark is lifted, in points: marks beyond it stand closer together, so all of them fit.
        static let highest = 16.0

        struct Mark: Equatable {
            var x: Double
            var lift: Double
        }

        let span: ClosedRange<Double>
        let width: Double

        func x(_ value: Double) -> Double {
            let (start, end) = (Self.radius + 1, width - Self.radius - 1)
            let extent = span.upperBound - span.lowerBound
            guard extent > 0 else { return width / 2 }
            return start + min(max((value - span.lowerBound) / extent, 0), 1) * (end - start)
        }

        /// The shaded part: an open bound reaches the line's end.
        func range(of target: Tendency) -> ClosedRange<Double> {
            let low = target.minimum.map(x) ?? 0
            return low...max(low, target.maximum.map(x) ?? width)
        }

        /// `values`' marks, in ascending order; those at one place, within a point, are stacked so that each one shows.
        func marks(_ values: [Double]) -> [Mark] {
            var stacks: [[Double]] = []
            for x in values.sorted().map(x) {
                if let first = stacks.last?.first, x - first < 1 {
                    stacks[stacks.count - 1].append(x)
                } else {
                    stacks.append([x])
                }
            }
            return stacks.flatMap { stack in
                let step = min(Self.step, Self.highest / Double(max(stack.count - 1, 1)))
                return stack.enumerated().map { Mark(x: $1, lift: Double($0) * step) }
            }
        }
    }
#endif
