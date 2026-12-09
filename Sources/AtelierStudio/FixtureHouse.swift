import AtelierCore
import Foundation

/// A house built from the repo's made-up fixtures, for tests and the app's UI checks: one room per fixture room, named
/// and slugged after it, in `catalog.rooms()` order, holding every fixture layout of that room as a variant named after
/// its fixture variant. `good` is active, and the empty `main` that `ProjectStore.create` writes is removed. The
/// house's `pieces/catalog.json` holds the made-up fixture pieces, when the fixtures have them (decision 307).
public enum FixtureHouse {
    /// Builds the house at `url`, replacing a fixture house already there. To never delete anything else, it refuses
    /// the owner's house directory, `House.standardURL()`, whatever it holds, and otherwise removes `url` only when it
    /// holds a `house.json` named `name`, or is an empty directory; any other `url` that exists is refused with
    /// `HouseError.unwritable` and left as it is.
    @discardableResult
    public static func build(at url: URL, catalog: FixtureCatalog, name: String = "Fixture House") throws -> House {
        try build(at: url, catalog: catalog, name: name, standardURL: House.standardURL())
    }

    /// `build`, refusing `standardURL` in place of `House.standardURL()`, so a test can show the refusal without
    /// going near the owner's house.
    @discardableResult
    static func build(at url: URL, catalog: FixtureCatalog, name: String = "Fixture House", standardURL: URL)
        throws -> House
    {
        func resolved(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }
        guard resolved(url) != resolved(standardURL) else {
            throw HouseError.unwritable(
                path: url.path, reason: "it is the owner's house, which a fixture house never replaces")
        }
        try clear(url, name: name)
        let house = try House.openOrCreate(at: url, name: name)
        for fixture in catalog.rooms() {
            let added = try house.addRoom(try catalog.room(fixture), name: fixture)
            let store = try house.store(forRoom: added.slug)
            for variant in catalog.layouts(forRoom: fixture) {
                try store.save(layout: try catalog.layout(room: fixture, variant: variant), variant: variant)
            }
            try store.setActiveVariant("good")
            try store.removeVariant(named: "main")
        }
        if FileManager.default.fileExists(atPath: catalog.piecesURL.path) {
            try PieceCatalog(house: house).write(try catalog.pieces())
        }
        return house
    }

    private static func clear(_ url: URL, name: String) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        // A folder holding only the house's lock counts as empty: a first write of `house.json` that failed leaves it
        // (decision 476).
        let isEmptyDirectory =
            isDirectory.boolValue
            && (try? FileManager.default.contentsOfDirectory(atPath: url.path)).map {
                Set($0).isSubset(of: [House.lockFile])
            } == true
        if !isEmptyDirectory {
            let existing: HouseManifest
            do {
                existing = try House.open(at: url).manifest()
            } catch {
                throw HouseError.unwritable(
                    path: url.path, reason: "it exists and is not a fixture house, so it is left as it is")
            }
            guard existing.name == name else {
                throw HouseError.unwritable(
                    path: url.path,
                    reason: "it holds the house '\(existing.name)', not '\(name)', so it is left as it is")
            }
        }
        try FileManager.default.removeItem(at: url)
    }
}
