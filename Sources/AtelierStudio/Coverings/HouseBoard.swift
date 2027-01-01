import AtelierCore
import Foundation

/// Where this Mac keeps the house project's window-board folder, when the owner named one (decision 897): a bookmark to
/// it in the app's own defaults under `houseBoardFolderBookmark`, as `HouseLocation` keeps the house's, never in the
/// house or in git. Drawing Room only reads from it; nothing is ever written there.
public struct HouseBoardLocation: @unchecked Sendable {
    public static let bookmarkKey = "houseBoardFolderBookmark"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The chosen folder, resolved from its bookmark; `nil` when none was chosen or it no longer resolves to a folder.
    public var chosenURL: URL? {
        guard let data = defaults.data(forKey: Self.bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI], bookmarkDataIsStale: &isStale)
        else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        if isStale { try? choose(url) }
        return url
    }

    /// Whether a folder was chosen, whether or not it can be found now.
    public var hasChoice: Bool { defaults.data(forKey: Self.bookmarkKey) != nil }

    public func choose(_ url: URL) throws {
        defaults.set(try url.bookmarkData(), forKey: Self.bookmarkKey)
    }

    public func clear() {
        defaults.removeObject(forKey: Self.bookmarkKey)
    }
}

/// The house project's window board, read: `windows.json` and `choices.json` from the owner's folder, at run time
/// (decision 897). Board numbers (`n`) join the two files and never leave this type: a room records no number.
///
/// The files' shapes, from the design: `windows.json` is `{windows: [...], groups: [...], extras: [...]}`; a window
/// carries `n`, `key`, `uid`, `name`, `type`, `w`, `h` and `mount`. `choices.json` is `{read, status, choices: {"<n>":
/// {type, fabric, color, mount, w, h}}}`. Reading is lenient about types (a number may be a string) and ignores what it
/// does not know. A group is read as `{n, members: [window numbers]}` (`windows` also reads as `members`): the design
/// does not give a group's keys, so this is an assumption, changeable, and a group whose shape differs is simply read as
/// no group.
public struct HouseBoard: Sendable, Equatable {
    public struct Window: Sendable, Equatable {
        /// The board's number, as text.
        public var n: String
        public var name: String?
        /// The window's kind in the board's words: casement, hung, French door, ….
        public var kind: String?
        /// The floor-level MagicPlan uid, when the board has one.
        public var uid: String?
        public var mount: String?
    }

    public struct Group: Sendable, Equatable {
        public var n: String
        public var members: [String]
    }

    public struct Choice: Sendable, Equatable {
        /// The board's type word: honeycomb, wood, sheerblind, drapery, select, full, roman, none.
        public var type: String
        public var fabric: String?
        public var color: String?
        public var mount: String?
        /// The maker, which every choice names since the board holds several (decision 2136).
        public var brand: String?
        /// Its fabrics by their IDs in the maker's catalog, one for each layer and "" for one the board leaves out, for a
        /// maker whose choices carry them.
        public var fabrics: [String] = []
    }

    public var windows: [Window]
    public var groups: [Group]
    public var choices: [String: Choice]

    public static let windowsFile = "windows.json"
    public static let choicesFile = "choices.json"

    public init(windows: [Window], groups: [Group], choices: [String: Choice]) {
        self.windows = windows
        self.groups = groups
        self.choices = choices
    }

    /// Reads the two files from `folder`, resolving links and refusing anything that is not a regular file of
    /// reasonable size (`SourceFile`). A missing `choices.json` is an error: the board without choices proposes nothing.
    public static func read(folder: URL) throws(HouseBoardError) -> HouseBoard {
        guard SourceFile.isFolder(folder) else { throw .notAFolder(folder.lastPathComponent) }
        let windowsData = try file(HouseBoard.windowsFile, in: folder)
        let choicesData = try file(HouseBoard.choicesFile, in: folder)
        return try read(windows: windowsData, choices: choicesData)
    }

    public static func read(windows windowsData: Data, choices choicesData: Data) throws(HouseBoardError) -> HouseBoard
    {
        let windowsRoot = try object(windowsData, name: windowsFile)
        let choicesRoot = try object(choicesData, name: choicesFile)
        let windows: [Window] = (windowsRoot["windows"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let n = text(entry["n"]) else { return nil }
            return Window(
                n: n, name: text(entry["name"]), kind: text(entry["type"]), uid: text(entry["uid"]),
                mount: text(entry["mount"]))
        }
        let groups: [Group] = (windowsRoot["groups"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let n = text(entry["n"] ?? entry["id"]) else { return nil }
            let list = (entry["members"] ?? entry["windows"]) as? [Any] ?? []
            let members = list.compactMap(text)
            return members.isEmpty ? nil : Group(n: n, members: members)
        }
        var choices: [String: Choice] = [:]
        for (n, value) in choicesRoot["choices"] as? [String: Any] ?? [:] {
            guard let entry = value as? [String: Any], let type = text(entry["type"]) else { continue }
            choices[n] = Choice(
                type: type, fabric: text(entry["fabric"]), color: text(entry["color"]), mount: text(entry["mount"]),
                brand: text(entry["brand"]), fabrics: (entry["fabrics"] as? [Any] ?? []).map { text($0) ?? "" })
        }
        return HouseBoard(windows: windows, groups: groups, choices: choices)
    }

    /// The products a choice may name: the one its first fabric's ID names, else those in its cloth and color. A product
    /// of another type than the choice is not its product, and a bare window has none (decision 2136).
    private static func products(
        for choice: Choice, type: CoveringType, in products: CoveringProductIndex
    ) -> [CoveringCatalogProduct] {
        guard type != .none else { return [] }
        if let fabric = choice.fabrics.first, let brand = choice.brand {
            let named = products.products(id: fabric, maker: brand).filter { $0.entry.type == type }
            if !named.isEmpty { return named }
        }
        return products.products(type: type, family: choice.fabric, color: choice.color, maker: choice.brand)
    }

    private static func file(_ name: String, in folder: URL) throws(HouseBoardError) -> Data {
        do {
            return try SourceFile.read(folder.appending(path: name)).data
        } catch {
            throw .unreadable(error.description)
        }
    }

    private static func object(_ data: Data, name: String) throws(HouseBoardError) -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw .malformed(name)
        }
        return object
    }

    /// A string or number read as trimmed text; `nil` for anything else and for empty text.
    private static func text(_ value: Any?) -> String? {
        let text: String
        switch value {
        case let string as String: text = string
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID():
            text = number.doubleValue == number.doubleValue.rounded() ? "\(number.intValue)" : "\(number)"
        default: return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

public enum HouseBoardError: Error, Sendable, Equatable, CustomStringConvertible {
    case notAFolder(String)
    case unreadable(String)
    case malformed(String)

    public var description: String {
        switch self {
        case .notAFolder(let name): "\(name) is not a folder."
        case .unreadable(let reason): reason
        case .malformed(let name): "\(name) is not a JSON object the window board reads."
        }
    }
}

/// What a room's windows would take from the house project's choices (decision 897). Never applied unasked.
public struct HouseCoveringsProposal: Sendable, Equatable {
    public struct Entry: Sendable, Equatable {
        public var openingID: String
        public var covering: WindowCovering
        /// The board's window name, for the person to recognize it; never a number.
        public var windowName: String?
        /// "One shade across 3 windows" when the choice belongs to a group.
        public var note: String?
        /// The catalog's product the choice names, when there is exactly one (decision 2133).
        public var product: CoveringCatalogProduct?
    }

    public struct Skipped: Sendable, Equatable {
        public var openingID: String
        public var reason: String
    }

    public var entries: [Entry]
    public var skipped: [Skipped]
    /// The room's openings with no `sourceUID`, which the board cannot reach until the match (decision 896) is applied.
    public var openingsWithoutUID: Int
    /// The board's windows with no uid, which no room can reach.
    public var boardWindowsWithoutUID: Int

    public var isEmpty: Bool { entries.isEmpty }

    /// "Coverings from the house project: 6 windows".
    public var title: String {
        "Coverings from the house project: \(entries.count) \(entries.count == 1 ? "window" : "windows")"
    }

    /// The room's coverings with this proposal applied: each entry replaces the room's covering on its opening (and any
    /// drapery over it); other openings keep theirs. In opening order.
    public func applied(to room: Room) -> [OpeningCovering] {
        var byOpening = Dictionary(
            (room.coverings ?? []).map { ($0.openingID, $0) }, uniquingKeysWith: { first, _ in first })
        for entry in entries {
            byOpening[entry.openingID] = OpeningCovering(openingID: entry.openingID, covering: entry.covering)
        }
        return room.openings.compactMap { byOpening[$0.id] }
    }

    /// How many entries would replace a covering the room already has.
    public func replacements(in room: Room) -> Int {
        entries.filter { entry in room.coverings?.contains { $0.openingID == entry.openingID } == true }.count
    }
}

extension HouseBoard {
    /// The board's type word as a covering type: honeycomb, wood (a wood blind), metal (an
    /// aluminum blind, drawn as a wood one; decision 2151), sheerblind, drapery, zebra, vertical, panel, roman and woven
    /// (woven wood, drawn as a Roman shade), none, and select, full, roller, solar, outdoor and dual (roller
    /// shades; decision 2136). `nil` for any other word.
    public static func coveringType(of word: String) -> CoveringType? {
        switch word.lowercased() {
        case "honeycomb": .honeycomb
        case "wood", "metal": .woodBlind
        case "sheerblind": .sheerBlind
        case "drapery": .drapery
        case "select", "full", "roller", "solar", "outdoor", "dual": .roller
        case "zebra": .zebra
        case "vertical": .vertical
        case "panel": .panel
        case "roman", "woven": .roman
        case "none": CoveringType.none
        default: nil
        }
    }

    /// The board's mount word as a mount: any word with "inside" or "inner", "outside" or "outer", or "door"; `nil`
    /// otherwise, which leaves the mount unset.
    public static func mount(of word: String?) -> CoveringMount? {
        guard let word = word?.lowercased() else { return nil }
        if word.contains("inside") || word.contains("inner") || word == "in" { return .inside }
        if word.contains("outside") || word.contains("outer") || word == "out" { return .outside }
        if word.contains("door") { return .onDoor }
        return nil
    }

    /// The choice for `window`: its own, else its group's.
    private func choice(for window: Window) -> (choice: Choice, group: Group?)? {
        if let own = choices[window.n] { return (own, nil) }
        for group in groups where group.members.contains(window.n) {
            if let shared = choices[group.n] { return (shared, group) }
            if let member = group.members.lazy.compactMap({ choices[$0] }).first { return (member, group) }
        }
        return nil
    }

    /// What `room`'s openings would take from this board, joined by `Opening.sourceUID` and the window's uid.
    /// A choice that names one of `products`, by its cloth and color, is that product in all but its swatch,
    /// which is stored when the proposal is applied (decision 2133).
    public func proposal(
        for room: Room, products: CoveringProductIndex = CoveringProductIndex()
    ) -> HouseCoveringsProposal {
        var entries: [HouseCoveringsProposal.Entry] = []
        var skipped: [HouseCoveringsProposal.Skipped] = []
        let byUID = Dictionary(
            windows.compactMap { window in window.uid.map { ($0, window) } }, uniquingKeysWith: { first, _ in first })
        for opening in room.openings {
            guard let uid = opening.sourceUID, let window = byUID[uid] else { continue }
            guard let found = choice(for: window) else { continue }
            guard let type = Self.coveringType(of: found.choice.type) else {
                skipped.append(
                    .init(
                        openingID: opening.id,
                        reason: "The board's choice \"\(found.choice.type.prefix(30))\" is not one Drawing Room reads.")
                )
                continue
            }
            guard opening.canTakeCovering else {
                skipped.append(
                    .init(
                        openingID: opening.id,
                        reason: opening.isDoor
                            ? "It is a door not marked as having glass; say it has, then read the board again."
                            : "It cannot take a covering."))
                continue
            }
            var mount = Self.mount(of: found.choice.mount) ?? Self.mount(of: window.mount)
            if let chosen = mount, !CoveringText.allowedMounts(for: opening).contains(chosen) { mount = nil }
            let words = [found.choice.color, found.choice.fabric].compactMap { $0 }
            var covering = WindowCovering(
                type: type, mount: type == .none ? nil : mount,
                material: found.choice.fabric.map { String($0.prefix(WindowCovering.maximumMaterialLength)) },
                description: type == .none
                    ? nil
                    : String(
                        ([CoveringText.type(type)] + words).joined(separator: ", ")
                            .prefix(WindowCovering.maximumDescriptionLength)),
                source: .imported(from: .houseProject, value: found.choice.type))
            var notes = found.group.map { ["One choice across \($0.members.count) windows."] } ?? []
            let named = Self.products(for: found.choice, type: type, in: products)
            let product = named.count == 1 ? named[0] : nil
            if named.count > 1 {
                notes.append(
                    "The catalog has \(named.count) products for this choice; choose one in the covering's sheet."
                )
            }
            if found.choice.fabrics.count > 1, type != .none {
                let layers = "It has \(found.choice.fabrics.count) layers"
                notes.append(product == nil ? "\(layers), drawn as one." : "\(layers); the first is drawn.")
            }
            if let product {
                covering.product = product.product
                covering.opacity = product.entry.opacity
                covering.color = product.entry.color
                covering.construction = product.entry.construction
            }
            entries.append(
                .init(
                    openingID: opening.id, covering: covering, windowName: window.name,
                    note: notes.isEmpty ? nil : notes.joined(separator: " "), product: product))
        }
        return HouseCoveringsProposal(
            entries: entries, skipped: skipped,
            openingsWithoutUID: room.openings.filter { $0.canTakeCovering && $0.sourceUID == nil }.count,
            boardWindowsWithoutUID: windows.filter { $0.uid == nil }.count)
    }
}
