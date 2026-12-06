#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// The house's rooms, each with how many things it still needs from a person, its pieces (`PiecesSection`) and its
    /// imports (`ImportsSection`). A room with things to fill in offers Fill In Room Details… on a secondary click.
    struct Sidebar: View {
        @Bindable var model: StudioModel

        var body: some View {
            // Rows drawn by hand rather than a selectable `List`, whose selection highlight a window snapshot draws as
            // a solid black bar over the row's text.
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    Text("House")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.top, 10)
                        .padding(.bottom, 4)
                    ForEach(model.rooms) { room in
                        RoomRow(
                            room: room,
                            isSelected: model.mode == .importing
                                ? room.id == model.annotation?.slug : room.id == model.selectedRoom,
                            isRunning: model.designRun.map { $0.roomSlug == room.id && !$0.isFinished } ?? false
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if room.id != model.selectedRoom || model.mode == .importing { model.selectRoom(room.id) }
                        }
                        .contextMenu {
                            Button("Fill In Room Details…") { model.annotateRoom(room.id) }
                                .disabled(room.problem != nil)
                        }
                    }
                    PiecesSection(model: model)
                    ImportsSection(model: model)
                }
                .padding(.horizontal, 8)
            }
            .background(.background.secondary)
        }
    }

    /// A room in the sidebar: its name with its type in words under it (decision 287), and how many annotation gaps it
    /// still has open, or why it cannot be opened.
    private struct RoomRow: View {
        let room: StudioModel.RoomEntry
        let isSelected: Bool
        /// A designer or critique run of the room is under way (decision 376).
        let isRunning: Bool

        var body: some View {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(room.name)
                        if let roomType = room.roomType {
                            Text(RoomTypeText.name(roomType))
                                .font(.caption)
                                .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: "square.split.bottomrightquarter")
                }
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                Spacer()
                if isRunning {
                    ProgressView()
                        .controlSize(.mini)
                        .help("A designer or critique run of this room is under way")
                }
                if let problem = room.problem {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .help(problem)
                } else if room.gapCount > 0 {
                    Text("\(room.gapCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                        .help(room.gapCount == 1 ? "1 thing to fill in" : "\(room.gapCount) things to fill in")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 5).fill(isSelected ? Color.accentColor : Color.clear))
        }
    }
#endif
