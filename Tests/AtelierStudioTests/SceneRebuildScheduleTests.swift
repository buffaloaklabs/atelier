import Foundation
import Testing

@testable import AtelierStudio

struct SceneRebuildScheduleTests {
    private func isAt(_ decision: SceneRebuildSchedule.Decision, _ time: Double) -> Bool {
        guard case .at(let scheduled) = decision else { return false }
        return abs(scheduled - time) < 1e-9
    }

    @Test func theFirstCheckRebuildsAtOnce() {
        var schedule = SceneRebuildSchedule()
        #expect(schedule.checkArrived(at: 10) == .now)
    }

    @Test func checksWithinTheIntervalWaitForItsEnd() {
        var schedule = SceneRebuildSchedule()
        #expect(schedule.checkArrived(at: 10) == .now)
        schedule.rebuilt(at: 10)
        #expect(isAt(schedule.checkArrived(at: 10.03), 10.1))
        // A second check before then is covered by the rebuild already waiting.
        #expect(schedule.checkArrived(at: 10.06) == .alreadyWaiting)
        schedule.rebuilt(at: 10.1)
        #expect(schedule.checkArrived(at: 10.25) == .now)
    }

    @Test func theEndOfADragAlwaysRebuilds() {
        var schedule = SceneRebuildSchedule()
        schedule.rebuilt(at: 10)
        #expect(isAt(schedule.checkArrived(at: 10.01), 10.1))
        #expect(schedule.dragEnded() == .now)
        // After the end the schedule starts over.
        #expect(schedule.checkArrived(at: 10.02) == .now)
    }

    @Test func theIntervalIsATenthOfASecond() {
        #expect(SceneRebuildSchedule.minimumInterval == 0.1)
    }
}
