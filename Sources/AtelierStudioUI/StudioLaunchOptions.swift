#if os(macOS)
    import Foundation

    /// What the app was asked to open, from its command line: the house, a room, a layout and a reference, Compare All,
    /// and a screenshot to write before quitting, for UI checks (`just mac-app-shots`).
    public struct StudioLaunchOptions: Sendable, Equatable {
        /// `--house <dir>`: open this house in place of `House.standardURL()`.
        public var house: URL?
        /// `--fixture-house <dir>`: build `FixtureHouse` there and open it.
        public var fixtureHouse: URL?
        /// `--room <slug>`
        public var room: String?
        /// `--layout <variant>`
        public var layout: String?
        /// `--reference <variant>`
        public var reference: String?
        /// `--compare-all`
        public var compareAll: Bool
        /// `--screenshot <file.png>`: write the window to the file and quit.
        public var screenshot: URL?

        public init(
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

        public enum ParseError: Error, Sendable, Equatable, CustomStringConvertible {
            case unknownOption(String)
            case missingValue(String)
            case conflicting(String, String)

            public var description: String {
                switch self {
                case .unknownOption(let option): "Unknown option '\(option)'."
                case .missingValue(let option): "'\(option)' needs a value."
                case .conflicting(let first, let second): "'\(first)' and '\(second)' cannot be used together."
                }
            }
        }

        /// The options in `arguments`, a process's arguments with `argv[0]` first. Skips `argv[0]` and the `-NS…` and
        /// `-Apple…` pairs Cocoa and Xcode pass (`-NSDocumentRevisionsDebugMode YES`).
        public static func parse(_ arguments: [String]) throws(ParseError) -> StudioLaunchOptions {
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
                case "--screenshot": options.screenshot = try fileURL(for: argument)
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
