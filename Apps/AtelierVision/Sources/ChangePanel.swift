import AtelierCore
import AtelierVisionKit
import SwiftUI
import UIKit

/// Change Pieces' panel (decision 2115), in the alignment panel's place: how to begin, what may be spent on models, and
/// Done. The words are `PieceChangingText`'s and the Mac's.
struct ChangePanel: View {
    let model: HeadsetModel
    let tracking: RoomTracking
    let speech: SpeechReader

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(PieceChangingText.title).font(.title2)
            Text(PieceChangingText.entry).foregroundStyle(.secondary)
            ForEach(lines, id: \.self) { line in Text(line) }
            if let changing = model.changing, let terms = changing.terms {
                if !changing.offers.isEmpty {
                    amounts(changing.offers, terms)
                } else if let left = PieceChangingText.left(terms) {
                    HStack {
                        Text(left).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button(PieceChangingText.more) { model.changeAskForMore() }.controlSize(.small)
                    }
                }
            }
            Button("Done") { model.stopChanging() }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 460)
        .glassBackgroundEffect()
    }

    private var lines: [String] {
        [
            tracking.problem, model.invalidLine, model.isConnected ? nil : PieceChangingText.notConnected,
            speech.problem,
        ].compactMap(\.self)
    }

    @ViewBuilder private func amounts(_ offers: [Int], _ terms: ChangeTerms) -> some View {
        Divider()
        Text(PieceChangingText.amount(terms))
        HStack {
            ForEach(offers, id: \.self) { cents in
                if cents == terms.usual {
                    Button(PieceChangingText.offer(cents)) { model.changeAllow(cents) }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button(PieceChangingText.offer(cents)) { model.changeAllow(cents) }
                }
            }
        }
    }
}

/// The card at the chosen piece: its name, what is heard or where its change stands, and what can be done about it.
struct ChangeCard: View {
    let model: HeadsetModel
    let speech: SpeechReader

    var body: some View {
        if let changing = model.changing, let title = model.changeTitle {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.headline)
                    Spacer(minLength: 12)
                    if changing.takesThumb, model.isConnected {
                        thumb(up: true, isLit: changing.isUp == true)
                        thumb(up: false, isLit: changing.isUp == false)
                    }
                    Button {
                        model.changeDeselect()
                    } label: {
                        Label("Close", systemImage: "xmark").labelStyle(.iconOnly)
                    }
                    .controlSize(.small)
                }
                if changing.isListening, let problem = speech.problem {
                    Text(problem)
                } else if changing.isListening {
                    Label(
                        changing.heard.isEmpty ? PieceChangingText.listening : changing.heard, systemImage: "mic.fill")
                } else if let state = changing.current?.state {
                    stands(state)
                }
                buttons(changing)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(18)
            .frame(width: 440)
            .glassBackgroundEffect()
        }
    }

    /// A button to look at and pinch, filled while the thumb is given (decision 2121).
    private func thumb(up: Bool, isLit: Bool) -> some View {
        let symbol = up ? "hand.thumbsup" : "hand.thumbsdown"
        return Button {
            model.changeThumb(up: up)
        } label: {
            Label(
                up ? PieceChangingText.like : PieceChangingText.dislike, systemImage: isLit ? symbol + ".fill" : symbol
            )
            .labelStyle(.iconOnly)
        }
        .tint(isLit ? (up ? .green : .red) : nil)
        .accessibilityAddTraits(isLit ? .isSelected : [])
    }

    @ViewBuilder private func stands(_ state: ChangeState) -> some View {
        if let product = state.product {
            let facts = [product.maker, product.price].compactMap(\.self)
            if !facts.isEmpty { Text(facts.joined(separator: " · ")) }
        }
        // The title is the product's name already.
        if state.line != state.product?.name { Text(state.line) }
        if let product = state.product {
            ForEach(product.notes, id: \.self) { note in
                Text(note).font(.callout).foregroundStyle(.secondary)
            }
            if let credit = product.credit { Text(credit).font(.caption).foregroundStyle(.secondary) }
        }
        if let choices = state.choices { self.choices(choices).disabled(!model.isConnected) }
    }

    @ViewBuilder private func choices(_ choices: [ChangeState.Choice]) -> some View {
        let pictured = choices.filter { $0.thumbnail != nil }
        if !pictured.isEmpty {
            ScrollView(.horizontal) {
                HStack {
                    ForEach(pictured) { choice in
                        // Shown from memory; nothing of it is saved (decision 1013).
                        if let data = choice.thumbnail, let image = UIImage(data: data) {
                            Button {
                                model.changeChoose(choice.id)
                            } label: {
                                Image(uiImage: image).resizable().scaledToFit().frame(width: 120, height: 120)
                            }
                            .buttonStyle(.plain)
                            .hoverEffect()
                            .accessibilityLabel(choice.title)
                        }
                    }
                }
            }
        }
        ForEach(choices.filter { $0.thumbnail == nil }) { choice in
            Button(choice.title) { model.changeChoose(choice.id) }
        }
    }

    private func buttons(_ changing: PieceChanging) -> some View {
        let all = changing.buttons(isConnected: model.isConnected)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: changing.isListening ? 170 : 120))], alignment: .leading)
        {
            ForEach(all) { button in
                if button == .keep {
                    Button(button.title) { model.changePress(button) }.buttonStyle(.borderedProminent)
                } else {
                    Button(button.title) { model.changePress(button) }
                }
            }
        }
    }
}

/// Where the owner types a change: a window, since a keyboard does not come up for a card in the room.
struct ChangeTypingWindow: View {
    static let windowID = "type-change"

    let model: HeadsetModel
    @State private var words = ""
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let title = model.changeTitle { Text(title).font(.title2) }
            TextField(PieceChangingText.typePrompt, text: $words)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(send)
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Send", action: send)
                    .buttonStyle(.borderedProminent)
                    .disabled(words.allSatisfy(\.isWhitespace))
            }
        }
        .padding(28)
        .onAppear { isFocused = true }
        .onDisappear { model.changeStopTyping() }
        // The mode ended, or another piece was chosen.
        .onChange(of: model.changing?.voice == .typing, initial: true) { _, isTyping in
            if !isTyping { dismiss() }
        }
    }

    private func send() {
        guard !words.allSatisfy(\.isWhitespace) else { return }
        model.changeSay(words)
        dismiss()
    }
}
