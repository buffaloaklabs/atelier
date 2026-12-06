import ArgumentParser
import AtelierCore
import Foundation

/// `atelier capture`: turn device captures into rooms and score them against tape-measure ground truth.
public struct CaptureCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "capture",
        abstract: "Extract rooms from device captures and compare them with tape-measure ground truth.",
        subcommands: [
            Extract.self, Truth.self, Compare.self, Synthesize.self, Magicplan.self, SynthesizeMagicplan.self,
        ]
    )

    public init() {}

    /// Which device produced a capture file.
    public enum Source: String, ExpressibleByArgument, CaseIterable, Sendable {
        /// A `VisionCaptureBundle` from the visionOS capture app.
        case vision
        /// A `CapturedRoom` JSON export from the iOS capture app.
        case roomplan
    }

    // MARK: extract

    public struct Extract: ParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Extract a room from a Vision Pro bundle or a RoomPlan export.",
            discussion: """
                Writes the room as JSON, and the extraction log (every wall closed, opening snapped and plane \
                discarded) when --log is given. After any warnings it lists what is still to supply by hand, such as \
                the room's type and how each door moves, or says the room is ready to design in. A RoomPlan export records no capture date, so the input file's \
                modification date is used. If the input does not decode, the decoding error is printed in full.
                """
        )

        @Option(help: "The device that produced the input: vision or roomplan.")
        var source: Source

        @Argument(help: "The capture file: a Vision Pro bundle or a RoomPlan CapturedRoom JSON export.")
        var input: String

        @Option(help: "The room's display name; its ID is derived from it.")
        var name: String

        @Option(help: "Where to write the room JSON.")
        var output: String

        @Option(help: "Where to write the extraction log JSON.")
        var log: String?

        @Flag(
            help: """
                Keep every wall at its measured angle. By default a wall within 2° of a multiple of 45° from the \
                room's dominant direction is turned onto it; the log records each turn and the summary states the \
                largest.
                """)
        var noSquaring = false

        @Option(
            help: ArgumentHelp(
                "Square walls within this many degrees of the room's grid instead of 2°.", valueName: "degrees"))
        var squaringDegrees: Double?

        @Option(
            name: .customLong("passage"),
            help: ArgumentHelp(
                "Add an open passage (archway) by hand: the wall ID, the meters from the wall's start to its near edge, "
                    + "and its width in meters. Repeatable. Use the values a 'possible passage' warning prints.",
                valueName: "wall-id:offset:width"),
            transform: { text in
                guard let span = PassageSpan(argument: text) else {
                    throw ValidationError(
                        "--passage '\(text)' is not <wall-id>:<offset>:<width> in meters, such as wall-2:1.2:0.9")
                }
                return span
            })
        var passages: [PassageSpan] = []

        public init() {}

        public func validate() throws {
            if noSquaring && squaringDegrees != nil {
                throw ValidationError("Pass --no-squaring or --squaring-degrees, not both.")
            }
            if let squaringDegrees, !(squaringDegrees >= 0 && squaringDegrees < 22.5) {
                throw ValidationError("--squaring-degrees must be at least 0 and less than 22.5.")
            }
        }

        /// The wall-loop tolerances this run extracts with.
        var tolerances: WallLoopBuilder.Tolerances {
            var tolerances = WallLoopBuilder.Tolerances.standard
            if noSquaring {
                tolerances.squaringAngleDegrees = 0
            } else if let squaringDegrees {
                tolerances.squaringAngleDegrees = squaringDegrees
            }
            return tolerances
        }

        /// The lines the extraction summary prints about squaring: always one, and a warning when a wall was turned
        /// more than `WallLoopBuilder.squaringWarningDegrees`.
        static func squaringSummary(_ log: ExtractionLog) -> [String] {
            guard let squaring = log.squaring, squaring.isEnabled else {
                return ["Squaring off: every wall keeps its measured angle."]
            }
            if squaring.foundDominantDirection == false {
                return ["Squaring found no dominant direction; every wall is as measured."]
            }
            var lines = [
                String(format: "Squaring on (within %.1f°): turned ", squaring.toleranceDegrees)
                    + "\(squaring.turnedWalls) \(squaring.turnedWalls == 1 ? "wall" : "walls"), "
                    + String(format: "largest turn %.2f°.", squaring.largestTurnDegrees)
            ]
            if squaring.largestTurnDegrees > WallLoopBuilder.squaringWarningDegrees {
                lines.append(
                    String(
                        format: "Warning: squaring turned a wall %.2f°, more than %.1f°; the room may really be out "
                            + "of square. Compare with an extraction using --no-squaring.",
                        squaring.largestTurnDegrees, WallLoopBuilder.squaringWarningDegrees))
            }
            return lines
        }

        /// One line per possible passage, with the `--passage` value that adds it, and a closing hint; none when the
        /// log lists none.
        static func passageSummary(_ log: ExtractionLog) -> [String] {
            let passages = log.possiblePassages ?? []
            guard !passages.isEmpty else { return [] }
            return passages.map { passage in
                String(
                    format: "Possible passage on %@: a %.3f m gap %.3f m from the wall's start was closed as wall.",
                    passage.wallID, passage.width, passage.offset)
            } + ["If it is an open archway, run this command again with this added at the end:"]
                + passages.map { "  --passage \($0.argument)" }
        }

        /// What is still to supply by hand, one line per `Room.annotationGaps` entry under a heading, or a line saying
        /// the room is ready.
        static func gapSummary(_ room: Room) -> [String] {
            let gaps = room.annotationGaps
            guard !gaps.isEmpty else { return ["Ready to design in: nothing is left to supply by hand."] }
            return ["Still to supply by hand:"] + gaps.map { "  - \($0.description)" }
        }

        public func run() throws {
            let url = URL(fileURLWithPath: input)
            let data = try Data(contentsOf: url)
            var standardError = StandardError()
            var extracted: ExtractedRoom
            do {
                switch Extract.decode(source: source, data: data, path: input) {
                case .failure(let failure):
                    print(failure.message, to: &standardError)
                    throw ExitCode.failure
                case .success(.vision(let bundle)):
                    extracted = try VisionCaptureExtractor(tolerances: tolerances).extract(bundle, name: name)
                case .success(.roomPlan(let capture)):
                    let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                    let modified = attributes?[.modificationDate] as? Date ?? Date()
                    extracted = try RoomPlanExtractor(capturedAt: modified, tolerances: tolerances).extract(
                        capture, name: name)
                }
            } catch let error as CaptureError {
                print("Extraction failed. \(error)", to: &standardError)
                throw ExitCode.failure
            }
            if !passages.isEmpty {
                do {
                    extracted = try extracted.addingPassages(passages)
                } catch {
                    print("Could not add the passage: \(error)", to: &standardError)
                    throw ExitCode.failure
                }
            }

            try ContractCoding.encoder.encode(extracted.room).write(to: URL(fileURLWithPath: output), options: .atomic)
            if let log {
                try ContractCoding.encoder.encode(extracted.log).write(to: URL(fileURLWithPath: log), options: .atomic)
            }
            let room = extracted.room
            print("Extracted \(room.walls.count) walls and \(room.openings.count) openings to \(output)")
            let warnings = extracted.log.warnings
            for line in ExtractionSummary.lines(extracted) + Extract.squaringSummary(extracted.log)
                + Extract.passageSummary(extracted.log)
            {
                print(line)
            }
            print(
                extracted.log.isComplete
                    ? "The capture covered the whole room."
                    : "Incomplete: the room was completed with geometry the capture did not contain.")
            if !warnings.isEmpty {
                print("\(warnings.count) warning(s):")
                for warning in warnings {
                    print("  \(warning)")
                }
            }
            for line in Extract.gapSummary(room) {
                print(line)
            }
        }

        /// A decoded capture file.
        enum Capture {
            case vision(VisionCaptureBundle)
            case roomPlan(RoomPlanCapture)
        }

        /// Why a capture file did not decode, in full.
        struct DecodeFailure: Error {
            var message: String
        }

        /// `data` decoded once as a capture of `source`, or the full decoding error.
        static func decode(source: Source, data: Data, path: String) -> Result<Capture, DecodeFailure> {
            do {
                switch source {
                case .vision:
                    return .success(.vision(try ContractCoding.decoder.decode(VisionCaptureBundle.self, from: data)))
                case .roomplan:
                    return .success(.roomPlan(try ContractCoding.decoder.decode(RoomPlanCapture.self, from: data)))
                }
            } catch {
                var message =
                    "\(path) does not decode as a \(source == .vision ? "Vision Pro bundle" : "RoomPlan export").\n"
                if let decoding = error as? DecodingError {
                    message += describe(decoding)
                } else {
                    message += String(describing: error)
                }
                if source == .roomplan {
                    message +=
                        "\nThe RoomPlan mirror was pinned in the simulator, not against a device export; the error "
                        + "above says which key or type differs."
                }
                return .failure(DecodeFailure(message: message))
            }
        }

        private static func describe(_ error: DecodingError) -> String {
            func path(_ context: DecodingError.Context) -> String {
                let keys = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
                return keys.isEmpty ? "the top level" : keys
            }
            switch error {
            case .keyNotFound(let key, let context):
                return "Missing key '\(key.stringValue)' at \(path(context)): \(context.debugDescription)\n\(error)"
            case .typeMismatch(let type, let context):
                return "Expected \(type) at \(path(context)): \(context.debugDescription)\n\(error)"
            case .valueNotFound(let type, let context):
                return "Missing \(type) value at \(path(context)): \(context.debugDescription)\n\(error)"
            case .dataCorrupted(let context):
                return "Corrupt data at \(path(context)): \(context.debugDescription)\n\(error)"
            @unknown default:
                return String(describing: error)
            }
        }
    }

    // MARK: truth

    public struct Truth: ParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Convert a tape-measure worksheet (feet and inches) into ground-truth JSON (meters)."
        )

        @Option(help: "The filled-in worksheet text file.")
        var worksheet: String

        @Option(help: "Where to write the ground-truth JSON.")
        var output: String

        public init() {}

        /// The worksheet's text, or an error that says to save it as UTF-8 plain text.
        static func worksheetText(_ data: Data, path: String) throws -> String {
            let utf16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
            guard !utf16, let text = String(data: data, encoding: .utf8) else {
                throw ValidationError(
                    "\(path) is not UTF-8 text\(utf16 ? " (it is UTF-16)" : ""). In TextEdit choose File > Save, "
                        + "set Plain Text Encoding to Unicode (UTF-8), and save; or make it again with `pbpaste`.")
            }
            return text
        }

        public func run() throws {
            let text = try Truth.worksheetText(Data(contentsOf: URL(fileURLWithPath: worksheet)), path: worksheet)
            let truth: GroundTruth
            do {
                truth = try GroundTruthWorksheet.parse(text)
            } catch {
                var standardError = StandardError()
                print("\(worksheet): \(error)", to: &standardError)
                throw ExitCode.failure
            }
            try ContractCoding.encoder.encode(truth).write(to: URL(fileURLWithPath: output), options: .atomic)
            print("Wrote \(truth.walls.count) walls and \(truth.openings.count) openings to \(output)")
        }
    }

    // MARK: compare

    public struct Compare: ParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Compare extracted rooms with ground truth and recommend the more accurate capture.",
            discussion: """
                Each room is labeled by its file name without `.room.json` or `.json`. The extraction log beside it, \
                `<label>.log.json` in the same directory, supplies the warning count when it exists.
                """
        )

        @Option(help: "The ground-truth JSON.")
        var truth: String

        @Argument(help: "Extracted room JSON files.")
        var rooms: [String]

        @Option(help: "Where to write the Markdown report; printed when omitted.")
        var output: String?

        public init() {}

        public func validate() throws {
            guard !rooms.isEmpty else { throw ValidationError("Pass at least one extracted room.") }
        }

        public func run() throws {
            let truthValue = try ContractCoding.decoder.decode(
                GroundTruth.self, from: Data(contentsOf: URL(fileURLWithPath: truth)))
            let candidates = try rooms.map { path -> (label: String, room: Room, log: ExtractionLog) in
                let url = URL(fileURLWithPath: path)
                let room = try ContractCoding.decoder.decode(Room.self, from: Data(contentsOf: url))
                let label = Compare.label(for: url)
                let logURL = url.deletingLastPathComponent().appendingPathComponent("\(label).log.json")
                let log =
                    (try? Data(contentsOf: logURL)).flatMap {
                        try? ContractCoding.decoder.decode(ExtractionLog.self, from: $0)
                    } ?? ExtractionLog()
                return (label, room, log)
            }
            let result = CaptureComparison.compare(truth: truthValue, candidates: candidates)
            if let output {
                try Data(result.markdown.utf8).write(to: URL(fileURLWithPath: output), options: .atomic)
                print("Wrote the comparison to \(output)")
                print(result.recommendation)
            } else {
                print(result.markdown, terminator: "")
            }
        }

        static func label(for url: URL) -> String {
            let name = url.lastPathComponent
            for suffix in [".room.json", ".json"] where name.hasSuffix(suffix) {
                return String(name.dropLast(suffix.count))
            }
            return name
        }
    }

    // MARK: synthesize

    public struct Synthesize: ParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Write a synthetic capture of a fixture room, to try the pipeline without a device."
        )

        @Option(help: "The fixture room's name, such as living-rect.")
        var room: String

        @Option(help: "The device to imitate: vision or roomplan.")
        var source: Source

        @Option(
            help: ArgumentHelp(
                "The noise preset: \(SyntheticCapture.Noise.presets.keys.sorted().joined(separator: " or ")).",
                valueName: "preset"))
        var noise = "standard"

        @Option(help: "The random seed; the same seed gives the same capture.")
        var seed: UInt64 = 1

        @Option(help: "The fixtures directory; found from ATELIER_FIXTURES_DIR or the current directory when omitted.")
        var fixtures: String?

        @Option(help: "Where to write the capture JSON.")
        var output: String

        public init() {}

        public func validate() throws {
            guard SyntheticCapture.Noise.presets[noise] != nil else {
                throw ValidationError(
                    "Unknown noise preset '\(noise)'; use \(SyntheticCapture.Noise.presets.keys.sorted().joined(separator: " or "))."
                )
            }
        }

        public func run() throws {
            let catalog = try fixtures.map { FixtureCatalog(root: URL(fileURLWithPath: $0)) } ?? FixtureCatalog()
            let fixture = try catalog.room(room)
            let preset = SyntheticCapture.Noise.presets[noise] ?? .standard
            let placement = SyntheticCapture.examplePlacement
            let data: Data
            switch source {
            case .vision:
                data = try ContractCoding.encoder.encode(
                    SyntheticCapture.visionBundle(from: fixture, worldFromRoom: placement, noise: preset, seed: seed))
            case .roomplan:
                data = try ContractCoding.encoder.encode(
                    SyntheticCapture.roomPlan(from: fixture, worldFromRoom: placement, noise: preset, seed: seed))
            }
            try data.write(to: URL(fileURLWithPath: output), options: .atomic)
            print("Wrote a \(noise) synthetic \(source.rawValue) capture of \(room) to \(output)")
        }
    }
}
