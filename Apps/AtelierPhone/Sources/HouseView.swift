import AtelierPhoneKit
import SwiftUI

/// The rooms beside the room open, or on a narrow screen the rooms and then the room.
struct HouseView: View {
    let model: PhoneModel

    var body: some View {
        NavigationSplitView {
            RoomList(model: model)
        } detail: {
            NavigationStack {
                if let slug = model.selectedRoom {
                    RoomView(model: model).id(slug)
                } else {
                    ContentUnavailableView("Choose a Room", systemImage: "square.split.bottomrightquarter")
                }
            }
        }
    }
}

private struct RoomList: View {
    let model: PhoneModel

    var body: some View {
        List(selection: Binding(get: { model.selectedRoom }, set: { model.select(room: $0) })) {
            if model.phase == .ready, let house = model.house {
                ForEach(house.floors) { floor in
                    Section(floor.title) {
                        ForEach(floor.rooms) { room in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(room.name)
                                if let problem = room.problem {
                                    Text(problem).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                                }
                            }
                            .tag(room.id)
                        }
                    }
                }
            }
        }
        .overlay { status }
        .navigationTitle(model.house?.name ?? "Drawing Room")
        .refreshable { await model.start() }
        .toolbar {
            if model.houses.count > 1 {
                Menu("House", systemImage: "house") {
                    Picker(
                        "House",
                        selection: Binding(
                            get: { model.house?.url }, set: { if let url = $0 { model.chooseHouse(url) } })
                    ) {
                        ForEach(model.houses, id: \.self) { Text($0.lastPathComponent).tag(Optional($0)) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch model.phase {
        case .looking:
            ProgressView("Looking for your house in iCloud…")
        case .noCloud:
            ContentUnavailableView(
                "iCloud Drive Is Off", systemImage: "icloud.slash",
                description: Text("Turn on iCloud Drive for Drawing Room in Settings to see your house here."))
        case .noHouse:
            ContentUnavailableView(
                "No House Yet", systemImage: "house",
                description: Text(
                    "Drawing Room is watching its iCloud Drive folder. Just after installing, your house can take a "
                        + "few minutes to appear."))
        case .failed(let reason):
            ContentUnavailableView(
                "The House Can’t Be Opened", systemImage: "exclamationmark.triangle", description: Text(reason))
        case .ready:
            if model.house?.rooms.isEmpty == true {
                ContentUnavailableView("No Rooms Yet", systemImage: "square.dashed")
            }
        }
    }
}
