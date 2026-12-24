import AtelierPhoneKit
import SwiftUI

/// Drawing Room for iPhone and iPad (decision 1467): the house from iCloud, to look at.
@main
struct DrawingRoomPhoneApp: App {
    @State private var model: PhoneModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        _model = State(initialValue: PhoneLaunch.model())
    }

    var body: some Scene {
        WindowGroup {
            HouseView(model: model)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    // Coming back reads the house again: iCloud may have been turned on, or changed it, meanwhile.
                    if phase == .active { Task { await model.start() } }
                }
        }
    }
}

/// How the app starts. In the simulator, `--house <folder>` shows a house in a plain folder, with `--room <slug>` and
/// `--look 3D` to open one, for screenshots of made-up houses; `--missing <file name>` stands for a file still in iCloud.
@MainActor
enum PhoneLaunch {
    static func model() -> PhoneModel {
        let scenes = FileManager.default.temporaryDirectory.appending(path: "Scenes", directoryHint: .isDirectory)
        #if targetEnvironment(simulator)
            if let folder = argument("--house") {
                let defaults = UserDefaults(suiteName: "screenshots") ?? .standard
                defaults.set(argument("--room"), forKey: "room")
                let source = FolderHouseSource(root: URL(filePath: folder))
                if let missing = argument("--missing") { source.unreachable = [missing] }
                let model = PhoneModel(source: source, defaults: defaults, sceneFolder: scenes)
                if let look = argument("--look").flatMap(PhoneModel.Look.init(rawValue:)) { model.show(look) }
                return model
            }
        #endif
        return PhoneModel(source: CloudHouseSource(), defaults: .standard, sceneFolder: scenes)
    }

    private static func argument(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
}
