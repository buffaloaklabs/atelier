#if os(macOS)
    import AtelierCore
    import Foundation

    /// What the app was asked to open, from its command line: the house, a room, a layout and a reference, Compare All
    /// and its selected rule, an edit to make, a room type to set, the style gallery, and a screenshot to write before
    /// quitting, for UI checks (`just mac-app-shots`).
    struct StudioLaunchOptions: Sendable, Equatable {
        /// `--house <dir>`: open this house in place of `House.standardURL()`.
        var house: URL?
        /// `--fixture-house <dir>`: build `FixtureHouse` there and open it.
        var fixtureHouse: URL?
        /// `--room <slug>`
        var room: String?
        /// `--layout <variant>`
        var layout: String?
        /// `--reference <variant>`
        var reference: String?
        /// `--compare-all`
        var compareAll: Bool
        /// `--rule <rule-id>`: with `--compare-all`, the rule whose row is selected.
        var rule: String?
        /// `--improve`: run Improve on the layout at launch, so a screenshot shows its sheet.
        var improve = false
        /// `--room-type <type>`: give the room this type at launch, as the inspector's Type picker would, so a
        /// screenshot shows the sidebar and the inspector after the change (`livingRoom`, …, `unspecified`).
        var roomType: RoomType?
        /// `--style-gallery`: open the style gallery at launch, so a screenshot shows it.
        var styleGallery = false
        /// `--hide-sidebar`: open with the sidebar collapsed.
        var hidesSidebar = false
        /// `--screenshot <file.png>`: write the window to the file and quit.
        var screenshot: URL?
        /// `--move <item>@<x>,<z>`: move an item of the layout to a room point in meters, as a drag would, and select
        /// it, so a screenshot shows the inspector after an edit.
        var move: Move?
        /// `--drag <item>@<x>,<z>`: grab an item and hold it at a room point without letting go, so a screenshot shows
        /// the window mid-drag, with the live check's plan and banner.
        var drag: Move?
        /// `--set-piece <item>=<piece-id>`: put a catalog piece on an item at launch, as Use in the picker would.
        var setPiece: PieceChoice?
        /// `--piece-picker <item>`: select the item and open the piece picker; `--screenshot` waits for its checks.
        var piecePicker: String?
        /// `--add <kind>@<x>,<z>`: add an item of the kind at that room point at launch, as Add Item and a click would.
        var add: Add?
        /// `--edit-piece <piece-id>`: open the piece sheet for a piece of the catalog.
        var editPiece: String?
        /// `--piece-proposal <file.json>`: open a new piece's sheet with the file's `PieceFormProposal` applied, as if a
        /// model had proposed it, so a screenshot shows the marks without a model call.
        var pieceProposal: URL?

        struct PieceChoice: Sendable, Equatable {
            var itemID: String
            var pieceID: String
        }

        struct Add: Sendable, Equatable {
            var kind: FurnitureKind
            var position: Vec2

            /// `tableLamp@1.4,3.2`.
            init?(_ text: String) {
                guard let move = Move(text), let kind = FurnitureKind(rawValue: move.itemID) else { return nil }
                self.kind = kind
                position = move.position
            }
        }

        struct Move: Sendable, Equatable {
            var itemID: String
            var position: Vec2

            init(itemID: String, position: Vec2) {
                self.itemID = itemID
                self.position = position
            }

            /// `armchair-1@3.4,1.2`.
            init?(_ text: String) {
                let parts = text.split(separator: "@", maxSplits: 1)
                guard parts.count == 2, !parts[0].isEmpty else { return nil }
                let numbers = parts[1].split(separator: ",").map { Double($0) }
                guard numbers.count == 2, let x = numbers[0], let z = numbers[1], x.isFinite, z.isFinite else {
                    return nil
                }
                self.init(itemID: String(parts[0]), position: Vec2(x: x, z: z))
            }
        }

        init(
            house: URL? = nil, fixtureHouse: URL? = nil, room: String? = nil, layout: String? = nil,
            reference: String? = nil, compareAll: Bool = false, screenshot: URL? = nil
        ) {
            self.house = house
            self.fixtureHouse = fixtureHouse
            self.room = room
            self.layout = layout
            self.reference = reference
            self.compareAll = compareAll
            self.screenshot = screenshot
        }

        enum ParseError: Error, Sendable, Equatable, CustomStringConvertible {
            case unknownOption(String)
            case missingValue(String)
            case invalidValue(String, String)
            case conflicting(String, String)

            var description: String {
                switch self {
                case .unknownOption(let option): "Unknown option '\(option)'."
                case .missingValue(let option): "'\(option)' needs a value."
                case .invalidValue(let option, let value): "'\(value)' is not a value '\(option)' takes."
                case .conflicting(let first, let second): "'\(first)' and '\(second)' cannot be used together."
                }
            }
        }

        /// The options in `arguments`, a process's arguments with `argv[0]` first. Skips `argv[0]` and the `-NS…` and
        /// `-Apple…` pairs Cocoa and Xcode pass (`-NSDocumentRevisionsDebugMode YES`).
        static func parse(_ arguments: [String]) throws(ParseError) -> StudioLaunchOptions {
            var options = StudioLaunchOptions()
            var remaining = arguments.dropFirst()[...]
            func value(for option: String) throws(ParseError) -> String {
                guard let value = remaining.popFirst(), !value.hasPrefix("--") else { throw .missingValue(option) }
                return value
            }
            func fileURL(for option: String) throws(ParseError) -> URL {
                URL(fileURLWithPath: try value(for: option))
            }
            while let argument = remaining.popFirst() {
                switch argument {
                case "--house": options.house = try fileURL(for: argument)
                case "--fixture-house": options.fixtureHouse = try fileURL(for: argument)
                case "--room": options.room = try value(for: argument)
                case "--layout": options.layout = try value(for: argument)
                case "--reference": options.reference = try value(for: argument)
                case "--compare-all": options.compareAll = true
                case "--hide-sidebar": options.hidesSidebar = true
                case "--improve": options.improve = true
                case "--style-gallery": options.styleGallery = true
                case "--room-type":
                    let text = try value(for: argument)
                    guard let roomType = RoomType(rawValue: text) else { throw .invalidValue(argument, text) }
                    options.roomType = roomType
                case "--rule": options.rule = try value(for: argument)
                case "--edit-piece": options.editPiece = try value(for: argument)
                case "--add":
                    let text = try value(for: argument)
                    guard let add = Add(text) else { throw .invalidValue(argument, text) }
                    options.add = add
                case "--piece-picker": options.piecePicker = try value(for: argument)
                case "--set-piece":
                    let text = try value(for: argument)
                    let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
                    guard parts.count == 2, !parts[0].isEmpty, Piece.isValidID(parts[1]) else {
                        throw .invalidValue(argument, text)
                    }
                    options.setPiece = PieceChoice(itemID: parts[0], pieceID: parts[1])
                case "--piece-proposal": options.pieceProposal = try fileURL(for: argument)
                case "--screenshot": options.screenshot = try fileURL(for: argument)
                case "--move":
                    let text = try value(for: argument)
                    guard let move = Move(text) else { throw .invalidValue(argument, text) }
                    options.move = move
                case "--drag":
                    let text = try value(for: argument)
                    guard let drag = Move(text) else { throw .invalidValue(argument, text) }
                    options.drag = drag
                case _ where argument.hasPrefix("-NS") || argument.hasPrefix("-Apple"):
                    _ = remaining.popFirst()
                default:
                    throw .unknownOption(argument)
                }
            }
            if options.house != nil && options.fixtureHouse != nil {
                throw .conflicting("--house", "--fixture-house")
            }
            return options
        }
    }
#endif
