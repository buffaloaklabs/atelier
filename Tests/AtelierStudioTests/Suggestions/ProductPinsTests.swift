import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Products pinned to a layout's items in `plans.json` (decision 1221).
struct ProductPinsTests {
    static let good = SuggestionLayoutKey(house: "h", room: "living-rect", variant: "good")

    @Test func aPinIsKeptByLayoutAndItem() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.setPin("MU-0003", for: Self.good.item("armchair-1"), keepingItems: ["armchair-1", "sofa-1"])
        #expect(try store.pins(for: Self.good) == ["armchair-1": "MU-0003"])
        let other = SuggestionLayoutKey(house: "h", room: "living-rect", variant: "no-lamps")
        #expect(try store.pins(for: other).isEmpty)
        #expect(Self.good.key == "h/living-rect/good")
        #expect(Self.good.item("armchair-1").key == "h/living-rect/good/armchair-1")
    }

    @Test func settingAPinDropsPinsOfItemsNoLongerInTheLayout() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let other = SuggestionLayoutKey(house: "h", room: "living-rect", variant: "no-lamps")
        try store.setPin("MU-0010", for: other.item("rug-1"), keepingItems: ["rug-1"])
        try store.setPin("MU-0001", for: Self.good.item("sofa-1"), keepingItems: ["sofa-1", "rug-1"])
        try store.setPin("MU-0002", for: Self.good.item("rug-1"), keepingItems: ["sofa-1", "rug-1"])
        try store.setPin("MU-0005", for: Self.good.item("sofa-1"), keepingItems: ["sofa-1"])
        #expect(try store.pins(for: Self.good) == ["sofa-1": "MU-0005"])
        #expect(try store.pins(for: other) == ["rug-1": "MU-0010"])
    }

    @Test func aNilPinRemovesIt() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.setPin("MU-0001", for: Self.good.item("sofa-1"), keepingItems: ["sofa-1", "rug-1"])
        try store.setPin("MU-0002", for: Self.good.item("rug-1"), keepingItems: ["sofa-1", "rug-1"])
        try store.setPin(nil, for: Self.good.item("sofa-1"), keepingItems: ["sofa-1", "rug-1"])
        #expect(try store.pins(for: Self.good) == ["rug-1": "MU-0002"])
        let text = try String(contentsOf: store.pinsFile, encoding: .utf8)
        #expect(!text.contains("sofa-1"))
    }

    @Test func aNewerPinsFileIsRefused() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        try Data(#"{"pins": {}, "schemaVersion": 2}"#.utf8).write(to: store.pinsFile)
        #expect(throws: SuggestionStoreError.newerVersion(path: store.pinsFile.path, version: 2)) {
            try store.pins(for: Self.good)
        }
        #expect(throws: SuggestionStoreError.newerVersion(path: store.pinsFile.path, version: 2)) {
            try store.setPin("MU-0001", for: Self.good.item("sofa-1"), keepingItems: ["sofa-1"])
        }
    }

    /// Only a pin still set to the product it was read as goes; one the owner set since stays.
    @Test func removingPinsKeepsOnesSetSince() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let items: Set = ["sofa-1", "rug-1"]
        try store.setPin("MU-0001", for: Self.good.item("sofa-1"), keepingItems: items)
        try store.setPin("MU-0002", for: Self.good.item("rug-1"), keepingItems: items)
        let removed = try store.removePins(["sofa-1": "MU-0001", "rug-1": "MU-0009"], of: Self.good)
        #expect(removed == ["sofa-1": "MU-0001"])
        #expect(try store.pins(for: Self.good) == ["rug-1": "MU-0002"])
    }

    /// A plan is built without pins it cannot read, and says so; the file is never written over.
    @Test func anUnreadablePinsFileIsLeftOutAndLeftAlone() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        #expect(store.pinsForMatching(Self.good).problem == nil)
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        let bytes = Data("not JSON".utf8)
        try bytes.write(to: store.pinsFile)
        let read = store.pinsForMatching(Self.good)
        #expect(read.pins.isEmpty)
        #expect(read.problem?.hasPrefix("Pinned products are ignored: ") == true)
        #expect(throws: SuggestionStoreError.self) { try store.removePins(["sofa-1": "MU-0001"], of: Self.good) }
        store.forgetChoices(house: "h", room: "living-rect")
        #expect(try Data(contentsOf: store.pinsFile) == bytes)
    }

    @Test func aDeletedLayoutsAndRoomsChoicesAreForgotten() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let layouts = [
            Self.good, SuggestionLayoutKey(house: "h", room: "living-rect", variant: "good-2"),
            SuggestionLayoutKey(house: "h", room: "living-rect-2", variant: "good"),
        ]
        let budget = Money(amount: 500, currency: "USD")
        for layout in layouts {
            try store.setPin("MU-0001", for: layout.item("sofa-1"), keepingItems: ["sofa-1"])
            try store.setRoomBudget(budget, for: layout)
            try store.setBudget(budget, for: layout.item("sofa-1"))
        }
        func kept() throws -> [Bool] {
            try layouts.map { layout in
                let pinned = try !store.pins(for: layout).isEmpty
                #expect(try (store.roomBudget(for: layout) != nil) == pinned)
                // An item's own budget goes with its layout too (decision 1485).
                #expect(try (store.budget(for: layout.item("sofa-1")) != nil) == pinned)
                return pinned
            }
        }
        store.forgetChoices(house: "h", room: "living-rect", variant: "good")
        #expect(try kept() == [false, true, true])
        store.forgetChoices(house: "h", room: "living-rect")
        #expect(try kept() == [false, false, true])
        // Nothing is written where nothing was chosen.
        let empty = SuggestionStore(dataDirectory: try temporaryDirectory())
        empty.forgetChoices(house: "h", room: "living-rect")
        #expect(!FileManager.default.fileExists(atPath: empty.root.path))
    }

    @Test func aLayoutsBudgetsAreReadAtOnce() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let sofa = Money(amount: 900, currency: "USD")
        let room = Money(amount: 4000, currency: "USD")
        try store.setBudget(sofa, for: Self.good.item("sofa-1"))
        try store.setBudget(
            sofa, for: SuggestionItemKey(house: "h", room: "living-rect", variant: "no-lamps", itemID: "rug-1"))
        try store.setRoomBudget(room, for: Self.good)
        let budgets = try store.budgets(for: Self.good)
        #expect(budgets.items == ["sofa-1": sofa] && budgets.room == room)
    }

    @Test func thePinsFileIsPlansJSON() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        #expect(store.pinsFile == store.root.appending(path: "plans.json"))
    }

    // MARK: A house moved to a folder of another name (decision 1937)

    private func dollars(_ amount: Int) -> Money { Money(amount: Decimal(amount), currency: "USD") }

    @Test func choicesFollowTheHousesFolderName() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let new = SuggestionLayoutKey(house: "H", room: "living-rect", variant: "good")
        let unlisted = SuggestionLayoutKey(house: "h", room: "living-rect-2", variant: "good")
        let another = SuggestionLayoutKey(house: "hh", room: "living-rect", variant: "good")
        for key in [Self.good, unlisted, another] {
            try store.setPin("MU-0001", for: key.item("sofa-1"), keepingItems: ["sofa-1"])
            try store.setBudget(dollars(900), for: key.item("sofa-1"))
            try store.setRoomBudget(dollars(6000), for: key)
        }
        try store.moveChoices(fromHouse: "h", to: "H", rooms: ["living-rect"])
        for key in [new, unlisted, another] {
            #expect(try store.pins(for: key) == ["sofa-1": "MU-0001"], "\(key.key)")
            #expect(try store.budget(for: key.item("sofa-1")) == dollars(900), "\(key.key)")
            #expect(try store.roomBudget(for: key) == dollars(6000), "\(key.key)")
        }
        #expect(try store.pins(for: Self.good).isEmpty)
        #expect(try store.budget(for: Self.good.item("sofa-1")) == nil)
        #expect(try store.roomBudget(for: Self.good) == nil)
    }

    /// Another house of the new name chose first: its choices stay, and the moved house's stay where they were.
    @Test func aChoiceUnderTheNewNameIsNeverReplaced() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let new = SuggestionLayoutKey(house: "H", room: "living-rect", variant: "good")
        try store.setPin("MU-0001", for: Self.good.item("sofa-1"), keepingItems: ["sofa-1", "rug-1"])
        try store.setPin("MU-0002", for: Self.good.item("rug-1"), keepingItems: ["sofa-1", "rug-1"])
        try store.setPin("MU-0009", for: new.item("sofa-1"), keepingItems: ["sofa-1"])
        try store.setRoomBudget(dollars(6000), for: Self.good)
        try store.setRoomBudget(dollars(100), for: new)
        try store.moveChoices(fromHouse: "h", to: "H", rooms: ["living-rect"])
        #expect(try store.pins(for: new) == ["sofa-1": "MU-0009", "rug-1": "MU-0002"])
        #expect(try store.pins(for: Self.good) == ["sofa-1": "MU-0001"])
        #expect(try store.roomBudget(for: new) == dollars(100))
        #expect(try store.roomBudget(for: Self.good) == dollars(6000))
    }

    /// One file that cannot be read is said and left, and the other is moved.
    @Test func anUnreadablePinsFileDoesNotKeepTheBudgets() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let new = SuggestionLayoutKey(house: "H", room: "living-rect", variant: "good")
        try store.setRoomBudget(dollars(6000), for: Self.good)
        try Data("not JSON".utf8).write(to: store.pinsFile)
        #expect(throws: SuggestionStoreError.self) {
            try store.moveChoices(fromHouse: "h", to: "H", rooms: ["living-rect"])
        }
        #expect(try store.roomBudget(for: new) == dollars(6000))
        #expect(try Data(contentsOf: store.pinsFile) == Data("not JSON".utf8))
    }

    @Test func aMoveWithNothingChosenWritesNothing() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.moveChoices(fromHouse: "h", to: "H", rooms: ["living-rect"])
        #expect(!FileManager.default.fileExists(atPath: store.pinsFile.path))
        #expect(!FileManager.default.fileExists(atPath: store.budgetsFile.path))
    }
}
