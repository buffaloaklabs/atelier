import Foundation
import Testing

@testable import AtelierStudio

/// `ImportShrink`: which sheets shrink into their import's row, and where to (decisions 700 to 702).
struct ImportShrinkTests {
    private let sidebar = CGRect(x: 0, y: 0, width: 236, height: 600)
    private let row = CGRect(x: 16, y: 300, width: 200, height: 34)
    private let header = CGRect(x: 16, y: 260, width: 200, height: 20)

    @Test func onlyAnImportThatGoesOnShrinksIntoItsRow() {
        let shrinking = ImportShrink.Dismissal.allCases.filter(\.shrinksIntoRow)
        #expect(shrinking == [.added, .continued, .closed, .setAside])
        #expect(!ImportShrink.Dismissal.stopped.shrinksIntoRow)
        #expect(!ImportShrink.Dismissal.finished.shrinksIntoRow)
    }

    @Test func aRowInViewIsTheTarget() {
        #expect(ImportShrink.target(row: row, sectionHeader: header, sidebar: sidebar) == .row)
    }

    @Test func aCollapsedRowShrinksToTheHeading() {
        #expect(ImportShrink.target(row: nil, sectionHeader: header, sidebar: sidebar) == .sectionHeader)
    }

    @Test func aRowScrolledOutShrinksToTheHeadingWhenItShows() {
        let below = row.offsetBy(dx: 0, dy: 700)
        #expect(ImportShrink.target(row: below, sectionHeader: header, sidebar: sidebar) == .sectionHeader)
    }

    @Test func rowAndHeadingScrolledOutShrinkToTheSidebarButton() {
        let below = CGRect(x: 16, y: 900, width: 200, height: 34)
        let heading = CGRect(x: 16, y: 860, width: 200, height: 20)
        #expect(ImportShrink.target(row: below, sectionHeader: heading, sidebar: sidebar) == .sidebarButton)
    }

    @Test func aHiddenSidebarShrinksToItsButton() {
        let hidden = CGRect(x: 0, y: 0, width: 0, height: 600)
        #expect(ImportShrink.target(row: row, sectionHeader: header, sidebar: hidden) == .sidebarButton)
        #expect(ImportShrink.target(row: row, sectionHeader: header, sidebar: nil) == .sidebarButton)
    }

    @Test func aRowHalfInViewCounts() {
        let half = CGRect(x: 16, y: 583, width: 200, height: 34)
        let less = CGRect(x: 16, y: 584, width: 200, height: 34)
        #expect(ImportShrink.isVisible(half, in: sidebar))
        #expect(!ImportShrink.isVisible(less, in: sidebar))
        #expect(!ImportShrink.isVisible(.zero, in: sidebar))
    }

    @Test func reduceMotionCrossfades() {
        #expect(ImportShrink.motion(reduceMotion: true) == .crossfade)
        #expect(ImportShrink.motion(reduceMotion: false) == .shrink)
        #expect(ImportShrink.duration == 0.35)
    }
}
