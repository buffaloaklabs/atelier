#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// A crop box's four corner handles over a fitted image (decisions 1190 and 1198): each dragged moves only its own
    /// corner, through `TileCropGeometry.dragging`, which keeps the box inside the image and at least
    /// `TileCropGeometry.minimumSide` pixels on each side. The caller draws the image and the box, names the coordinate
    /// space the handles are placed in, and decides what a dragged crop becomes: the tile correction view snaps it to a
    /// plank floor's seams, the wall art sheet takes it as it is.
    struct CropBox: View {
        let crop: SurfaceTile.PixelRect
        let geometry: TileCropGeometry
        /// The coordinate space the image's view names, in which the handles are placed and dragged.
        let space: String
        let onDrag: (SurfaceTile.PixelRect) -> Void
        /// Moves a corner by whole pixels, for the keys and VoiceOver; without it the corner moves as a drag's would
        /// (decision 1707).
        var onNudge: ((TileCropGeometry.Corner, _ dx: Int, _ dy: Int) -> Void)?
        @Environment(\.studioColors) private var colors

        /// A corner handle's side, in points.
        static let handleSide: CGFloat = 12

        var body: some View {
            ZStack(alignment: .topLeading) {
                ForEach(TileCropGeometry.Corner.allCases, id: \.self) { corner in
                    handle(corner)
                }
            }
        }

        private func handle(_ corner: TileCropGeometry.Corner) -> some View {
            let point = geometry.point(of: corner, of: crop)
            return RoundedRectangle(cornerRadius: 2)
                .fill(colors.accent)
                .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(colors.handleOutline, lineWidth: 1.5) }
                .frame(width: Self.handleSide, height: Self.handleSide)
                .contentShape(Rectangle().inset(by: -6))
                .position(x: point.x, y: point.y)
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named(space))
                        .onChanged { value in
                            let dragged = geometry.dragging(
                                corner, of: crop, to: (Double(value.location.x), Double(value.location.y)))
                            if dragged != crop { onDrag(dragged) }
                        }
                )
                .focusable()
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                    let step = press.modifiers.contains(.shift) ? Self.largeStep : 1
                    switch press.key {
                    case .leftArrow: nudge(corner, -step, 0)
                    case .rightArrow: nudge(corner, step, 0)
                    case .upArrow: nudge(corner, 0, -step)
                    default: nudge(corner, 0, step)
                    }
                    return .handled
                }
                .accessibilityElement()
                .accessibilityLabel(Self.name(of: corner))
                .accessibilityValue(Self.place(of: corner, crop: crop))
                .accessibilityAction(named: "Move Left") { nudge(corner, -Self.largeStep, 0) }
                .accessibilityAction(named: "Move Right") { nudge(corner, Self.largeStep, 0) }
                .accessibilityAction(named: "Move Up") { nudge(corner, 0, -Self.largeStep) }
                .accessibilityAction(named: "Move Down") { nudge(corner, 0, Self.largeStep) }
        }

        /// Pixels an arrow with Shift and VoiceOver's actions move a corner; an arrow alone moves it one. Changeable.
        static let largeStep = 10

        private func nudge(_ corner: TileCropGeometry.Corner, _ dx: Int, _ dy: Int) {
            if let onNudge {
                onNudge(corner, dx, dy)
            } else {
                let moved = geometry.nudging(corner, of: crop, dx: dx, dy: dy)
                if moved != crop { onDrag(moved) }
            }
        }

        /// "120 pixels from the left, 88 from the top".
        static func place(of corner: TileCropGeometry.Corner, crop: SurfaceTile.PixelRect) -> String {
            let pixel = TileCropGeometry.pixel(of: corner, of: crop)
            return "\(pixel.x) pixels from the left, \(pixel.y) from the top"
        }

        static func name(of corner: TileCropGeometry.Corner) -> String {
            switch corner {
            case .topLeft: "The box's top-left corner"
            case .topRight: "The box's top-right corner"
            case .bottomLeft: "The box's bottom-left corner"
            case .bottomRight: "The box's bottom-right corner"
            }
        }
    }
#endif
