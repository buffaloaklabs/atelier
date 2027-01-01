#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// What the owner writes about the room, which every prompt about it carries (decision 2152).
    struct RoomAboutSheet: View {
        let model: StudioModel
        @State private var text: String
        @FocusState private var isFocused: Bool
        @Environment(\.studioColors) private var colors

        init(model: StudioModel, draft: String) {
            self.model = model
            _text = State(initialValue: draft)
        }

        private var isSaving: Bool { model.roomAbout?.isSaving == true }
        private var problem: String? { RoomAboutText.tooLong(text) }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(RoomAboutText.title)
                    .font(.headline)
                    .foregroundStyle(colors.text)
                TextEditor(text: $text)
                    .font(.body)
                    .frame(height: 150)
                    .focused($isFocused)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(RoomAboutText.placeholder)
                                .font(.body)
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 5)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.quaternary))
                    .disabled(isSaving)
                    .accessibilityLabel(RoomAboutText.title)
                    .accessibilityHint(RoomAboutText.placeholder)
                if let message = problem ?? model.roomAbout?.error {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(RoomAboutText.caption)
                    .font(.callout)
                    .foregroundStyle(colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { model.dismissRoomAbout() }
                        .keyboardShortcut(.cancelAction)
                        .disabled(isSaving)
                    Button("Save") {
                        let text = text
                        Task { await model.saveRoomAbout(text) }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving || problem != nil || RoomAbout.tidied(text) == model.roomAbout?.start)
                }
            }
            .padding(20)
            .frame(width: 460)
            .interactiveDismissDisabled(isSaving)
            .onAppear { isFocused = true }
        }
    }
#endif
