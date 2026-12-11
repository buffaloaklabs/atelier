import Foundation

/// The motion that shows where an import went when its sheet goes down and the import goes on in the background
/// (decisions 700 to 703): the sheet shrinks into its row of "Waiting to import", and the row is highlighted.
public enum ImportShrink {
    /// How a sheet over an import went down.
    public enum Dismissal: Sendable, Equatable, CaseIterable {
        /// The address sheet read an address, and the new row reads the page.
        case added
        /// A decision confirmed (a generation, a library's model, looking further, a retry or a discard), and the row
        /// works on in the background.
        case continued
        /// Close: the row goes on as it was.
        case closed
        /// The placing step or the piece sheet set aside: the row is ready to place again, or retextures (decision 615).
        case setAside
        /// Stop Importing or Cancel: the row is gone.
        case stopped
        /// The piece saved: the row is done and gone.
        case finished

        /// Whether the sheet shrinks into the row: only when the row is still there to land on.
        public var shrinksIntoRow: Bool {
            switch self {
            case .added, .continued, .closed, .setAside: true
            case .stopped, .finished: false
            }
        }
    }

    /// Where the sheet shrinks to.
    public enum Target: Sendable, Equatable {
        /// The import's own row.
        case row
        /// "Waiting to import (n)", when the row is collapsed or scrolled out of view.
        case sectionHeader
        /// The toolbar's sidebar button, when the sidebar is hidden or the heading is out of view too.
        case sidebarButton
    }

    /// How the sheet goes.
    public enum Motion: Sendable, Equatable {
        /// Shrinks and moves onto the target.
        case shrink
        /// Fades where it stands while the row is highlighted, under Reduce Motion.
        case crossfade
    }

    /// The motion's length in seconds.
    public static let duration: TimeInterval = 0.35
    /// How long the row stays highlighted once the motion ends.
    public static let highlightDuration: TimeInterval = 1.2
    /// The share of a frame's height that must show in the sidebar for it to count as in view.
    public static let visibleShare: Double = 0.5

    public static func motion(reduceMotion: Bool) -> Motion {
        reduceMotion ? .crossfade : .shrink
    }

    /// The target, from the frames found in the window: the row's and the section heading's (`nil` when they are not
    /// drawn, as under a collapsed section) and the sidebar's visible area, all in one coordinate space. A sidebar
    /// narrower than a point is hidden.
    public static func target(row: CGRect?, sectionHeader: CGRect?, sidebar: CGRect?) -> Target {
        guard let sidebar, sidebar.width >= 1, sidebar.height >= 1 else { return .sidebarButton }
        if let row, isVisible(row, in: sidebar) { return .row }
        if let sectionHeader, isVisible(sectionHeader, in: sidebar) { return .sectionHeader }
        return .sidebarButton
    }

    /// Whether at least `visibleShare` of `frame`'s height shows inside `area`, and some of its width.
    public static func isVisible(_ frame: CGRect, in area: CGRect) -> Bool {
        guard frame.height > 0, frame.width > 0 else { return false }
        let shown = frame.intersection(area)
        guard !shown.isNull, shown.width > 0 else { return false }
        return shown.height >= frame.height * visibleShare
    }
}
