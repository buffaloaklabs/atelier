#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// The active layout's rating on the score card (decision 1247): five stars, "rated before your edits" when the
    /// layout has changed since, and the note of a layout that has stars.
    struct RatingRow: View {
        let model: StudioModel

        var body: some View {
            // Another house has another model, and its row is another row: the old one's note field goes, and so saves
            // what was typed in it to the house it was typed in.
            RatingContent(model: model).id(ObjectIdentifier(model))
        }
    }

    private struct RatingContent: View {
        let model: StudioModel
        @Environment(\.studioColors) private var colors

        var body: some View {
            if let target = model.activeTarget {
                let state = model.ratingState(variant: target.variant)
                VStack(alignment: .leading, spacing: 4) {
                    RatingStars(state: state) { stars in Task { await model.rate(stars) } }
                        .disabled(!model.canRate)
                        .contextMenu { RateItems(model: model) }
                    if state.isStale {
                        Text(TasteText.ratedBeforeEdits)
                            .font(.caption)
                            .foregroundStyle(colors.secondaryText)
                    }
                    if state != .none {
                        RatingNoteField(
                            model: model, layoutKey: StudioModel.key(target.room, target.variant), stored: state.note)
                    }
                }
            }
        }
    }

    /// Five stars, each a button, so VoiceOver and the keyboard reach them one by one.
    struct RatingStars: View {
        let state: TasteRatingState
        let rate: (Int) -> Void
        @Environment(\.studioColors) private var colors
        @Environment(\.studioAppearance) private var appearance

        var body: some View {
            HStack(spacing: 2) {
                ForEach(TasteRatings.Entry.starRange, id: \.self) { count in
                    let isFilled = count <= (state.stars ?? 0)
                    Button {
                        rate(count)
                    } label: {
                        Image(systemName: isFilled ? "star.fill" : "star")
                            .font(.system(size: 14))
                            .foregroundStyle(isFilled && !state.isStale ? colors.accent : colors.secondaryText)
                            .opacity(RatingStars.opacity(of: state, in: appearance))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(TasteText.menuTitle(count)) (⌥⌘\(count))")
                    .accessibilityLabel(TasteText.menuTitle(count))
                    .accessibilityAddTraits(count == state.stars && !state.isStale ? .isSelected : [])
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(TasteText.accessibilityLabel(state))
        }

        /// How strongly the stars are drawn: at half for a rating from before the edits, except under Increase Contrast,
        /// where the secondary color alone sets it apart.
        static func opacity(of state: TasteRatingState, in appearance: StudioAppearance) -> Double {
            state.isStale && !appearance.increasedContrast ? 0.5 : 1
        }
    }

    /// The rating's note, one line, saved on Return and on leaving the field.
    private struct RatingNoteField: View {
        let model: StudioModel
        /// The layout shown, as `StudioModel.key` names it.
        let layoutKey: String
        let stored: String
        @State private var note = ""
        /// Which layout the typed note is for, so it never lands on one shown meanwhile: the yaw field's bookkeeping
        /// (decision 1398), with a layout's key in place of an item's ID.
        @State private var entry = YawFieldEntry()
        @FocusState private var isFocused: Bool

        var body: some View {
            TextField("Note", text: $note)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .focused($isFocused)
                .onSubmit(submit)
                .help("Why you rated it so, at most \(TasteRatings.Entry.noteLimit) characters")
                .accessibilityLabel("Rating note")
                .onAppear(perform: fill)
                .onChange(of: note) {
                    entry.edited(note, item: layoutKey)
                    model.ratingNoteDraft = entry.typedFor.map { (layout: $0, text: note) }
                }
                .onChange(of: layoutKey) {
                    // A note typed for the layout shown before is saved to it, before the field shows the new one's.
                    submit()
                    fill()
                }
                // A note being typed stays when the stored one changes.
                .onChange(of: stored) { if entry.typedFor == nil { fill() } }
                .onChange(of: isFocused) {
                    model.isEditingNote = isFocused
                    if !isFocused { submit() }
                }
                .onDisappear {
                    model.isEditingNote = false
                    submit()
                }
        }

        private func fill() {
            let text = model.ratingNote(ofLayout: layoutKey)
            entry.fill(text)
            note = text
        }

        private func submit() {
            guard let typed = entry.take(note) else { return }
            model.ratingNoteDraft = nil
            model.saveRatingNote(typed.text, ofLayout: typed.itemID)
            fill()
        }
    }

    /// Layout > Rate (decision 1247); nothing in a launch that keeps no ratings.
    struct RateMenu: View {
        let model: StudioModel

        var body: some View {
            if model.keepsRatings {
                Menu("Rate") { RateItems(model: model, hasShortcuts: true) }
                    .disabled(!model.canRate)
            }
        }
    }

    /// 1 to 5 stars, the current rating checked, and Clear Rating: the Layout menu's, with ⌥⌘1 to ⌥⌘5 and ⌥⌘0, and
    /// the stars' context menu.
    struct RateItems: View {
        let model: StudioModel
        var hasShortcuts = false

        var body: some View {
            let state = model.activeVariant.map(model.ratingState(variant:)) ?? TasteRatingState.none
            ForEach(TasteRatings.Entry.starRange, id: \.self) { count in
                Toggle(
                    TasteText.menuTitle(count),
                    isOn: Binding(
                        get: { state.stars == count && !state.isStale },
                        set: { _ in Task { await model.rate(count) } })
                )
                .keyboardShortcut(shortcut(count))
                .disabled(!model.canRate)
            }
            Divider()
            Button("Clear Rating") { Task { await model.rate(nil) } }
                .keyboardShortcut(shortcut(0))
                .disabled(!model.canRate || state == .none)
        }

        private func shortcut(_ digit: Int) -> KeyboardShortcut? {
            hasShortcuts ? KeyboardShortcut(KeyEquivalent(Character("\(digit)")), modifiers: [.option, .command]) : nil
        }
    }
#endif
