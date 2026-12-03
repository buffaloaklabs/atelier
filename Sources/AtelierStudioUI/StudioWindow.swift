#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// The studio's window: the rooms on the left and the selected room on the right. Task 18 fills in the canvas, the
    /// reference plan, the strip of layouts and the inspector.
    struct StudioWindow: View {
        @Bindable var model: StudioModel

        var body: some View {
            // A plain split rather than `NavigationSplitView`, whose floating sidebar draws in layers a window snapshot
            // cannot capture, so `--screenshot` would show it empty.
            HSplitView {
                List(selection: roomSelection) {
                    Section("Rooms") {
                        ForEach(model.rooms) { room in
                            RoomRow(room: room).tag(room.id)
                        }
                    }
                }
                .listStyle(.inset)
                .frame(minWidth: 200, idealWidth: 240, maxWidth: 320)
                detail
                    .frame(minWidth: 500)
            }
        }

        private var roomSelection: Binding<String?> {
            Binding(
                get: { model.selectedRoom },
                set: { slug in
                    if let slug { model.selectRoom(slug) }
                })
        }

        @ViewBuilder
        private var detail: some View {
            if let room = model.rooms.first(where: { $0.id == model.selectedRoom }) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(room.name).font(.title2.bold())
                    if let variant = model.activeVariant {
                        Text("Layout: \(variant)").foregroundStyle(.secondary)
                    }
                    Text("\(model.variants.count) layouts").foregroundStyle(.secondary)
                    if let notice = model.notice {
                        Text(notice.message).foregroundStyle(.red)
                    }
                    Spacer()
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ContentUnavailableView("No Room Selected", systemImage: "square.split.2x2")
            }
        }
    }

    /// A room in the sidebar: its name, and how many things it still needs from a person.
    private struct RoomRow: View {
        let room: StudioModel.RoomEntry

        var body: some View {
            HStack {
                Text(room.name)
                Spacer()
                if room.problem != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .help(room.problem ?? "")
                } else if room.gapCount > 0 {
                    Text("\(room.gapCount)")
                        .font(.caption.monospacedDigit())
                        .padding(.horizontal, 6)
                        .background(.orange.opacity(0.25), in: Capsule())
                        .help("\(room.gapCount) things to fill in")
                }
            }
        }
    }
#endif
