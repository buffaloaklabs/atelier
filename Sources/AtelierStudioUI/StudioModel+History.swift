#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The inspector's History group: the active layout's newest steps, read off the main actor while the group is open
    /// (decision 1527).
    extension StudioModel {
        /// What the last read of a layout's history gave, and the layout it was of.
        struct HistoryReading: Equatable, Sendable {
            /// The layout's `StudioModel.key`.
            var key: String
            /// `nil` when the file could not be read.
            var history: LayoutHistory?
            /// Why it could not be.
            var problem: String?
        }

        /// The active layout's history as last read; `nil` until its first read lands.
        var shownHistory: HistoryReading? {
            guard let historyReading, historyReading.key == activeKey else { return nil }
            return historyReading
        }

        /// Whether Show Earlier Steps would read more.
        var canShowEarlierHistory: Bool {
            shownHistory?.history?.hasEarlier == true && historyLimit < LayoutHistory.maximumSteps
        }

        /// Reads the active layout's history again, in place of any read under way; nothing while the group is closed.
        /// The steps shown stay until the new ones land. Called when the group opens and whenever a session or the
        /// layout shown changes, which every edit, undo, redo, answer and reload does, and when `history.jsonl` changes
        /// on disk.
        func refreshHistory() {
            historyTask?.cancel()
            historyTask = nil
            guard showsHistory, let store = openRoom?.store, let activeVariant, let key = activeKey else { return }
            let limit = historyLimit
            historyTask = Task.detached(priority: .userInitiated) { [weak self] in
                let reading: HistoryReading
                do throws(ProjectStoreError) {
                    reading = HistoryReading(
                        key: key, history: try LayoutHistory.read(variant: activeVariant, in: store, limit: limit))
                } catch {
                    reading = HistoryReading(key: key, problem: Notice(unread: error).message)
                }
                await self?.historyRead(reading)
            }
        }

        /// Takes a read that was not replaced meanwhile: a replaced one was canceled on this actor.
        private func historyRead(_ reading: HistoryReading) {
            guard !Task.isCancelled else { return }
            historyReading = reading
        }

        /// Show Earlier Steps: a page more of them.
        func showEarlierHistory() {
            guard canShowEarlierHistory else { return }
            historyLimit = min(historyLimit + LayoutHistory.pageSize, LayoutHistory.maximumSteps)
            refreshHistory()
        }

        // MARK: Restore to Here

        /// Whether `step` offers Restore to Here: an edit of the layout shown whose session holds the layout it left,
        /// other than the layout as it is (decision 1772).
        func offersRestore(_ step: HistoryStep) -> Bool {
            guard step.editsLayout, let session, let earlier = session.layout(afterStepAt: step.date) else {
                return false
            }
            return earlier != session.layout
        }

        /// Whether any of `steps` edited the layout and cannot be gone back to.
        func hasStepsNotRestorable(_ steps: [HistoryStep]) -> Bool {
            guard let session else { return false }
            return steps.contains { $0.editsLayout && session.layout(afterStepAt: $0.date) == nil }
        }

        /// Whether Restore to Here may be pressed: when a finding may be ignored.
        var canRestoreHistory: Bool {
            canIgnoreFindings
        }

        /// Puts the layout back as it stood after `step`, as one undoable step, after the edits asked for before it. When
        /// it cannot be put back exactly nothing is written, and the notice says why.
        func restoreHistory(to step: HistoryStep) async {
            guard canRestoreHistory, let target = activeTarget else { return }
            let date = step.date
            let outcome = await commit(to: target) { session throws(EditSessionError) in
                try session.restore(toStepAt: date)
            }
            guard activeTarget == target else { return }
            if case .invalid = outcome { notice = Notice(message: HistoryText.restoreNoLongerFits) }
            // No outcome also comes of a save that failed, whose own notice stands: the layout is still held then.
            if outcome == nil, session?.layout(afterStepAt: date) == nil {
                notice = Notice(message: HistoryText.notRestorable)
            }
        }

        /// Returns once the last read asked for has landed; for screenshots and tests.
        func waitForHistory() async {
            while let task = historyTask {
                await task.value
                if historyTask == task { return }
            }
        }

        /// The names the steps' IDs stand for.
        var historyNames: HistoryNames {
            HistoryNames(
                pieces: Dictionary(pieces.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }),
                styles: Dictionary(
                    StudioModel.profiles(in: playbook).map { ($0.id, PieceStyleText.title(of: $0, starts: true)) },
                    uniquingKeysWith: { first, _ in first }))
        }
    }
#endif
