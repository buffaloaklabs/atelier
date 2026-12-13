import AtelierCore
import Foundation

/// The bake-off's style vocabulary (decision 830): every style profile the loaded playbook holds, shipped and the
/// override's, sorted by title, then the personal profile. The page's choices, the judge's prompt and verdicts, the
/// metrics and the report all read this one list; nothing in the bake-off names a profile by count.
public enum BakeoffProfiles {
    /// The profiles of `playbook`, styles by title (case folded, then by ID), then the personal profile.
    public static func vocabulary(_ playbook: Playbook) -> [DesignProfile] {
        sorted(playbook.profiles) + (playbook.personal.map { [$0] } ?? [])
    }

    /// `profiles` by title, case folded, then by ID.
    public static func sorted(_ profiles: [DesignProfile]) -> [DesignProfile] {
        profiles.sorted { ($0.title.lowercased(), $0.id) < ($1.title.lowercased(), $1.id) }
    }
}
