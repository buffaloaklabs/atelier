#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// What the owner chooses in Suggest… and Products, written off the main actor (decision 1761): `suggestions/.lock`
    /// is held for as long as a catalog is being indexed, and a wait for it must not hold the window. The writes run one
    /// at a time in the order asked, a quit waits for them (decision 1565), and what is read meanwhile takes a choice
    /// not written yet as made.
    extension StudioModel {
        /// A choice asked for whose write has not ended.
        struct PendingChoice: Identifiable {
            enum Kind: Equatable {
                /// An item's budget, or a layout's (`SuggestionLayoutKey.key`), by its key; no budget clears it.
                case budget(Money?, key: String)
                /// Not Interested under a style, or under none.
                case dismissal(productID: String, profileID: String?)
                /// Show Again under a style, or under none (decision 2100).
                case shownAgain(productID: String, profileID: String?)
                /// Pins set or cleared, or a deleted layout's choices forgotten.
                case other
            }

            let id: Int
            let kind: Kind
        }

        /// Runs `write` over `store` once every choice asked for before it is written, then `then` with its result, on
        /// the main actor. The write is made even when the model is gone by then.
        @discardableResult
        func writeChoice<Value: Sendable>(
            _ kind: PendingChoice.Kind, in store: SuggestionStore,
            _ write: @escaping @Sendable (SuggestionStore) throws(SuggestionStoreError) -> Value,
            then: @escaping @MainActor (StudioModel, Result<Value, SuggestionStoreError>) -> Void = { _, _ in }
        ) -> Task<Void, Never> {
            lastChoiceID += 1
            let id = lastChoiceID
            pendingChoices.append(PendingChoice(id: id, kind: kind))
            let before = choicesTask
            let task = Task { [weak self] in
                await before?.value
                let result = await Task.detached(priority: .userInitiated) {
                    () -> Result<Value, SuggestionStoreError> in
                    Result { () throws(SuggestionStoreError) in try write(store) }
                }.value
                guard let self else { return }
                self.pendingChoices.removeAll { $0.id == id }
                then(self, result)
            }
            choicesTask = task
            return task
        }

        /// Waits until every choice asked for so far is written, for tests.
        func waitForChoices() async {
            await choicesTask?.value
        }

        /// The budget last asked for under `key` and not written yet: `.some(nil)` for one being cleared, `nil` when none
        /// is pending.
        func pendingBudget(_ key: String) -> Money?? {
            for choice in pendingChoices.reversed() {
                if case .budget(let budget, key) = choice.kind { return .some(budget) }
            }
            return nil
        }

        /// The products whose dismissal under `profileID`, or whose showing again, is not written yet: `true` for one
        /// last dismissed, `false` for one last shown again.
        func pendingDismissals(profileID: String?) -> [String: Bool] {
            pendingChoices.reduce(into: [:]) { pending, choice in
                switch choice.kind {
                case .dismissal(let productID, profileID): pending[productID] = true
                case .shownAgain(let productID, profileID): pending[productID] = false
                case .dismissal, .shownAgain, .budget, .other: break
                }
            }
        }

        /// The budget kept for `item`: the one last asked for, else the stored one.
        func budget(for item: SuggestionItemKey, in store: SuggestionStore) -> Money? {
            pendingBudget(item.key) ?? (try? store.budget(for: item))
        }

        /// The room budget kept for `layout`: the one last asked for, else the stored one.
        func roomBudget(for layout: SuggestionLayoutKey, in store: SuggestionStore) -> Money? {
            pendingBudget(layout.key) ?? (try? store.roomBudget(for: layout))
        }
    }
#endif
