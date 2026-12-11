import AtelierVisionKit
import SwiftUI

/// The window: what the headset shows and from where, pairing, and Show in Room.
struct StatusWindow: View {
    let model: HeadsetModel
    @State private var roomShown = false
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Drawing Room").font(.largeTitle)
            Text(model.statusLine).font(.title3)
            ForEach(lines, id: \.self) { line in
                Text(line).foregroundStyle(.secondary)
            }
            Divider()
            pairing
            Spacer(minLength: 0)
            HStack {
                Button(roomShown ? "Hide Room" : "Show in Room") {
                    Task { await toggleRoom() }
                }
                .disabled(model.scene == nil && !roomShown)
                Spacer()
                if model.pairedMacName != nil {
                    Button("Unpair", role: .destructive) { Task { await model.unpair() } }
                }
            }
        }
        .padding(32)
    }

    private var lines: [String] {
        [model.networkLine, model.missingModelsLine, model.anotherRoomLine].compactMap(\.self)
    }

    @ViewBuilder private var pairing: some View {
        if let code = model.pairingCode {
            VStack(alignment: .leading, spacing: 12) {
                Text("Type this code in Drawing Room on your Mac:")
                Text(code.digits).font(.system(size: 64, weight: .semibold, design: .monospaced))
                    .accessibilityLabel(code.digits.map(String.init).joined(separator: " "))
                if let message = model.pairingMessage { Text(message).foregroundStyle(.secondary) }
                Button("Cancel") { Task { await model.endPairing() } }
            }
        } else if model.pairingLocked {
            VStack(alignment: .leading, spacing: 12) {
                if let message = model.pairingMessage { Text(message) }
                Button("New Code") { Task { await model.newCode() } }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if let mac = model.pairedMacName {
                    Text("Paired with \(mac).")
                } else {
                    Text(HeadsetModel.unpairedLine)
                }
                if let message = model.pairingMessage { Text(message).foregroundStyle(.secondary) }
                Button(model.pairedMacName == nil ? "Pair with a Mac" : "Pair with Another Mac") {
                    Task { await model.pairWithAMac() }
                }
            }
        }
    }

    private func toggleRoom() async {
        if roomShown {
            await dismissImmersiveSpace()
            roomShown = false
        } else {
            switch await openImmersiveSpace(id: RoomImmersiveView.spaceID) {
            case .opened: roomShown = true
            default: roomShown = false
            }
        }
    }
}
