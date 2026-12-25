#if os(macOS)
    import AtelierStudio
    import SwiftUI

    extension View {
        /// Tells VoiceOver of notices, ended runs, the designer's answers and imports that need the owner, all of which
        /// appear away from its cursor (decision 1709).
        func announcesNews(of model: StudioModel) -> some View {
            onChange(of: model.notice) { _, notice in
                if let notice { announce(SpokenText.lengths(in: notice.message)) }
            }
            .onChange(of: model.endedRunNews) { old, news in
                if old == nil, let news { announce(news) }
            }
            .onChange(of: model.conversation.turns.last?.id) { _, id in
                if id != nil, let turn = model.conversation.turns.last { announce(SpokenNews.answer(turn.answer)) }
            }
            .onChange(of: model.importNews) { old, news in
                for (id, words) in news where old[id] != words { announce(words) }
            }
        }
    }

    /// What VoiceOver is told (decision 1709).
    extension StudioModel {
        /// What a run that has ended came to; `nil` with none, and while one is under way.
        var endedRunNews: String? {
            guard let run = designRun, run.isFinished else { return nil }
            let stages = run.cards.map(\.stage)
            if run.kind == .critique {
                return SpokenNews.critique(chose: stages.contains { if case .chose = $0 { true } else { false } })
            }
            let saved = stages.count { if case .saved = $0 { true } else { false } }
            return SpokenNews.designerRun(saved: saved, notMade: stages.count - saved)
        }

        /// The imports that wait on the owner or have stopped, in words, by row.
        var importNews: [UUID: String] {
            Dictionary(
                importItems.compactMap { item in
                    SpokenNews.importRow(name: item.name, status: item.status).map { (item.id, $0) }
                }, uniquingKeysWith: { first, _ in first })
        }
    }
#endif
