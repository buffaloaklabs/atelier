import AtelierPhoneKit
import SwiftUI

/// The rooms beside the room open, or on a narrow screen the rooms and then the room.
struct HouseView: View {
    let model: PhoneModel
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        NavigationSplitView {
            RoomList(model: model, showsStatus: sizeClass == .compact)
        } detail: {
            NavigationStack {
                if let slug = model.selectedRoom {
                    RoomView(model: model).id(slug)
                } else if model.phase != .ready {
                    HouseStatus(model: model)
                } else {
                    ContentUnavailableView("Choose a Room", systemImage: "square.split.bottomrightquarter")
                }
            }
        }
    }
}

private struct RoomList: View {
    let model: PhoneModel
    /// Beside the detail pane, which says it, the list does not say it too.
    let showsStatus: Bool

    var body: some View {
        List(selection: Binding(get: { model.selectedRoom }, set: { model.select(room: $0) })) {
            if model.phase == .ready, let house = model.house {
                if let problem = model.houseProblem {
                    Text(problem).font(.callout).foregroundStyle(.secondary)
                }
                ForEach(house.floors) { floor in
                    Section {
                        ForEach(floor.rooms) { room in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(room.name)
                                if let problem = room.problem {
                                    Text(problem).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isButton)
                            .tag(room.id)
                        }
                    } header: {
                        // A house whose floors are unknown has one, without a name.
                        if !floor.title.isEmpty { Text(floor.title) }
                    }
                }
            }
        }
        .overlay { if showsStatus || model.phase == .ready { HouseStatus(model: model) } }
        .navigationTitle(model.house?.name ?? "Drawing Room")
        .refreshable { await model.start() }
        .toolbar {
            if model.houses.count > 1 {
                Menu("House", systemImage: "house") {
                    Picker(
                        "House",
                        selection: Binding(
                            get: { model.chosenHouse }, set: { if let url = $0 { model.chooseHouse(url) } })
                    ) {
                        ForEach(model.houses, id: \.self) { Text($0.lastPathComponent).tag(Optional($0)) }
                    }
                }
            }
        }
    }
}

/// Why there are no rooms to show, or nothing when there are.
private struct HouseStatus: View {
    let model: PhoneModel

    var body: some View {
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
