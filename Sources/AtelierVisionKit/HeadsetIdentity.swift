import DrawingRoomLink
import Foundation

/// The headset's ID, made once and kept in `headset-id.json`, so a Mac paired with it finds it again after a relaunch
/// (decision 528). The name is the device's, read each launch.
public enum HeadsetIdentity {
    private struct Saved: Codable {
        var id: UUID
    }

    /// The advert for `name`, its ID read from `folder` or made and saved there.
    public static func advert(in folder: URL, name: String) -> ServiceAdvert {
        let file = folder.appending(path: "headset-id.json")
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            return ServiceAdvert(id: saved.id, name: name)
        }
        let made = UUID()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(Saved(id: made)).write(to: file, options: .atomic)
        return ServiceAdvert(id: made, name: name)
    }
}
