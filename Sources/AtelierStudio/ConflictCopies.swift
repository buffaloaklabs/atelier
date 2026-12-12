import AtelierCore
import Foundation

/// The copies iCloud Drive makes when two Macs write one file at once (decision 752): `room 2.json` beside
/// `room.json`, `history 3.jsonl` beside `history.jsonl`, `good 2.json` beside `designs/good.json`. Nothing reads them
/// as part of the house: every reader opens a file by its own name. They are listed so the person can look at them.
public enum ConflictCopies {
    /// The conflict copies among the files directly in `folder` and in its `subfolders` (`designs/` by default): each
    /// file named
    /// `<stem> <n>.<ext>`, a space then digits, whose `<stem>.<ext>` is beside it, and whose path relative to `folder`
    /// (`designs/good 2.json`) is not in `listed`, the files a manifest names. Hidden files are never copies. Sorted
    /// by path.
    public static func find(in folder: URL, listed: Set<String>, subfolders: [String] = ["designs"]) -> [URL] {
        var found: [URL] = []
        for subfolder in [""] + subfolders {
            let directory = subfolder.isEmpty ? folder : folder.appending(path: subfolder)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
            let present = Set(names)
            for name in names where !name.hasPrefix(".") {
                guard let original = originalName(of: name), present.contains(original) else { continue }
                let relative = subfolder.isEmpty ? name : "\(subfolder)/\(name)"
                guard !listed.contains(relative) else { continue }
                let url = directory.appending(path: name)
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                found.append(url)
            }
        }
        return found.sorted { $0.path < $1.path }
    }

    /// `room.json` for `room 2.json`; `nil` for a name that is not `<stem> <digits>.<ext>`.
    static func originalName(of name: String) -> String? {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        let base = name[..<dot]
        let ext = name[dot...]
        guard let space = base.lastIndex(of: " ") else { return nil }
        let number = base[base.index(after: space)...]
        let stem = base[..<space]
        guard !stem.isEmpty, !number.isEmpty, number.allSatisfy(\.isASCII), number.allSatisfy(\.isNumber) else {
            return nil
        }
        return String(stem + ext)
    }
}

extension House {
    /// The conflict copies in the room `slug`'s package; a variant file its manifest lists is never one.
    public func conflictCopies(forRoom slug: String) throws(HouseError) -> [URL] {
        let store = try store(forRoom: slug)
        let listed = Set(((try? store.manifest())?.variants ?? []).map(\.file))
        return ConflictCopies.find(in: store.url, listed: listed)
    }

    /// The conflict copies of the house's own files, such as `house 2.json`. Room packages are folders, never copies.
    public func conflictCopies() -> [URL] {
        ConflictCopies.find(in: url, listed: [], subfolders: [])
    }

    /// The conflict copies in the piece catalog: `pieces/catalog 2.json`, `pieces/models/<id> 2.usdz` (decision 757).
    public func pieceConflictCopies() -> [URL] {
        ConflictCopies.find(in: url.appending(path: "pieces"), listed: [], subfolders: ["models"])
    }
}
