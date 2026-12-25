#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// `--built-in-sheet`'s value (decision 1734): add a built-in of a kind, or change one, its kind in its run or its
    /// whole run.
    struct BuiltInSheetLaunch: Sendable, Equatable {
        enum Action: Sendable, Equatable {
            case add(FixedFeature.Kind)
            case change(String, FeatureFinishScope.Reach)
        }

        var action: Action
        var text: String

        /// From `add`, `add@<kind>`, `<feature-id>`, `<feature-id>@kindInRun` or `<feature-id>@run`; `nil` for anything
        /// else.
        init?(_ text: String) {
            let parts = text.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.allSatisfy({ !$0.isEmpty }) else { return nil }
            self.text = text
            if parts[0] == "add" {
                let name = parts.count == 1 ? FixedFeature.Kind.baseCabinet.rawValue : parts[1]
                guard let kind = FixedFeature.Kind(rawValue: name) else { return nil }
                action = .add(kind)
            } else {
                let name = parts.count == 1 ? FeatureFinishScope.Reach.feature.rawValue : parts[1]
                guard let reach = FeatureFinishScope.Reach(rawValue: name),
                    [.feature, .kindInRun, .run].contains(reach)
                else { return nil }
                action = .change(parts[0], reach)
            }
        }
    }

    extension StudioLaunchOptions {
        /// `--built-in-sheet` (decision 1734), on the terms of `--closet-sheet`: `--fixture-house` and `--room`, never
        /// `--house`, since its Save writes the room, and nothing that would hold the sheet or be held by it.
        func checkBuiltInSheetOption() throws(ParseError) {
            guard builtInSheet != nil else { return }
            try checkRoomSheet("--built-in-sheet", besides: (closetSheet != nil, "--closet-sheet"))
        }
    }

    extension StudioModel {
        /// Opens the built-in sheet as `launch` asks, or says that it could not, unless the sheet said why itself.
        func openBuiltInSheet(for launch: BuiltInSheetLaunch) {
            let earlier = notice
            switch launch.action {
            case .add(let kind): openBuiltInSheet(adding: kind)
            case .change(let id, let reach):
                if let room = session?.room.room {
                    let row = BuiltInFinishes.rows(in: room).first { $0.featureIDs.contains(id) }
                    let scope = BuiltInFinishes.scopes(for: id, in: room).first { $0.reach == reach }
                    if let row, let scope {
                        openBuiltInSheet(changing: row.featureIDs, selecting: scope.featureIDs)
                    }
                }
            }
            if builtInSheet == nil && notice == earlier {
                notice = Notice(message: "The built-in sheet could not be opened over this room.")
            }
        }
    }
#endif
