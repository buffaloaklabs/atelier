import ArgumentParser
import AtelierCore
import AtelierStudio
import AtelierUSD
import Foundation

#if os(macOS)
    import AtelierObjectCapture
#endif

/// `atelier pieces`: a piece's model from the command line (decision 428), and a MagicPlan plan's furniture as owned
/// pieces (decision 570).
public struct PiecesCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "pieces",
        abstract: "Build and normalize a piece's 3D model, or add a MagicPlan plan's furniture as pieces.",
        subcommands: [Capture.self, SynthesizeCapture.self, Magicplan.self, JudgeStyles.self]
    )

    public init() {}

    /// What builds models from photos: unbound by default, the live processor on macOS through
    /// `AtelierCommand.withLiveParts`. Tests bind a stand-in, so no test runs photogrammetry
    /// (`noTestRunsPhotogrammetry`).
    @TaskLocal public static var processor: (any CaptureProcessing)? = nil

    static var liveProcessor: (any CaptureProcessing)? {
        #if os(macOS)
            PhotogrammetryCaptureProcessor()
        #else
            nil
        #endif
    }

    /// `atelier pieces capture`: an object capture or a folder of photos to a working model, and optionally a full one,
    /// each turned and stood on the floor as the studio writes it.
    public struct Capture: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "capture",
            abstract: "Build a piece's model from an object capture or a folder of photos.",
            discussion: """
                Builds a medium-detail model, and with --full-output a full-detail one in the same pass, from a Reality \
                Composer .objcap package or a folder of at least 10 photos, with Object Capture on this Mac; or takes a \
                .usdz as it is. Each is written turned by --turn degrees (counterclockwise from above), centered on x \
                and z and standing on y = 0. Prints the progress, the photos skipped, and each model's size and file \
                size. This works the Mac's processor and graphics hard for minutes. Exit 0; 1 when processing fails; 2 \
                on a usage error.
                """
        )

        @Argument(help: "A .objcap package, a folder of photos, or a .usdz model.")
        var input: String

        @Option(help: "The medium-detail model to write (.usdz).")
        var output: String

        @Option(help: "Also build the full-detail model and write it here (.usdz).")
        var fullOutput: String?

        @Option(help: "Degrees to turn the model, counterclockwise from above.")
        var turn: Double = 0

        public init() {}

        public func run() async throws {
            var standardError = StandardError()
            for path in [output] + (fullOutput.map { [$0] } ?? []) where !path.lowercased().hasSuffix(".usdz") {
                throw ValidationError("\(path) does not end .usdz.")
            }
            guard turn.isFinite else { throw ValidationError("--turn must be a number of degrees.") }
            if let fullOutput,
                URL(fileURLWithPath: fullOutput).standardizedFileURL == URL(fileURLWithPath: output).standardizedFileURL
            {
                throw ValidationError("--output and --full-output name the same file.")
            }
            let source: PieceCapture
            do {
                source = try PieceCapture.read(URL(fileURLWithPath: input))
            } catch {
                throw ValidationError(error.description)
            }
            let work = FileManager.default.temporaryDirectory.appending(
                path: "atelier-capture-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: work) }

            var made: [CaptureDetail: URL] = [:]
            switch source {
            case .model(let url):
                made[.medium] = url
            case .objectCapture, .photos:
                guard let processor = PiecesCommand.processor else {
                    print(
                        "Object Capture is not available (it runs only on macOS, or none is bound).",
                        to: &standardError)
                    throw ExitCode.failure
                }
                var outputs: [CaptureDetail: URL] = [.medium: work.appending(path: "medium.usdz")]
                if fullOutput != nil { outputs[.full] = work.appending(path: "full.usdz") }
                print("Building from \(source.photoCount) photos; this works the Mac hard for a few minutes.")
                let last = LastPrinted()
                do {
                    let result = try await processor.process(images: source.images!, outputs: outputs) { progress in
                        let percent = Int((progress.fraction * 100).rounded())
                        if last.advance(to: percent / 10) {
                            print("  \(percent)% \(progress.stage ?? "") (\(progress.skippedPhotos) skipped)")
                        }
                    }
                    made = result.models
                    print("Skipped \(result.skippedPhotos) of \(source.photoCount) photos.")
                } catch {
                    print(error.description, to: &standardError)
                    throw ExitCode.failure
                }
            }
            for (detail, path) in [(CaptureDetail.medium, output), (.full, fullOutput)] {
                guard let path else { continue }
                guard let model = made[detail] else {
                    print("No \(detail.rawValue)-detail model was made.", to: &standardError)
                    throw ExitCode.failure
                }
                let target = URL(fileURLWithPath: path)
                do {
                    let measured = try PieceModelNormalizer.write(modelAt: model, turnedBy: turn, to: target)
                    let bytes = (try? FileManager.default.attributesOfItem(atPath: target.path)[.size] as? Int64) ?? 0
                    let size = [measured.bounds.width, measured.bounds.depth, measured.bounds.height]
                        .map(Length.feetAndInches).joined(separator: " × ")
                    print(
                        "\(detail.rawValue.capitalized): \(target.path), \(size), "
                            + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                } catch {
                    print(error.description, to: &standardError)
                    throw ExitCode.failure
                }
            }
        }
    }

    /// `atelier pieces synthesize-capture`: a made-up Reality Composer capture package for screenshots and tests by
    /// hand: a `Settings.json`, placeholder photos that are not photos, and a made-up chair as the phone's model.
    public struct SynthesizeCapture: ParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "synthesize-capture",
            abstract: "Write a made-up object capture package (.objcap) holding a made-up model.",
            discussion: """
                Writes <output>: Settings.json, images/ with 12 placeholder files named as the phone names its photos \
                (not real photos, so Object Capture cannot process them), models/<name>.usdz (a made-up chair of boxes, \
                turned by --turn degrees and off center, as a capture's frame may leave it) and an empty checkpoint/. \
                Exit 0; 2 on a usage error.
                """
        )

        @Option(help: "The package to write, ending .objcap.")
        var output: String

        @Option(help: "Degrees the made-up chair is turned in its file.")
        var turn: Double = 90

        @Flag(help: "Write a made-up L-shaped sectional instead of a chair.")
        var sectional = false

        public init() {}

        public func run() throws {
            guard output.lowercased().hasSuffix(".objcap") else {
                throw ValidationError("\(output) does not end .objcap.")
            }
            let package = URL(fileURLWithPath: output, isDirectory: true)
            try? FileManager.default.removeItem(at: package)
            let images = package.appending(path: "images", directoryHint: .isDirectory)
            let folders = ["checkpoint", "models"].map { package.appending(path: $0, directoryHint: .isDirectory) }
            for folder in [images] + folders {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            let settings = #"{"versionNumber":"1.0","isFlipped":false,"isObjectMaskingEnabled":true}"#
            try Data(settings.utf8).write(to: package.appending(path: "Settings.json"))
            for index in 0..<12 {
                let name = String(format: "%05d.%09d.HEIC", index * 3, 120_000_000 * index)
                try Data("made-up placeholder, not a photo".utf8).write(to: images.appending(path: name))
            }
            let name = package.deletingPathExtension().lastPathComponent
            try SyntheticPieceModel.write(
                sectional ? SyntheticPieceModel.sectional : SyntheticPieceModel.chair, turnedBy: turn,
                movedBy: SIMD3(0.35, 0.04, -0.2), to: package.appending(path: "models/\(name).usdz"))
            print("Wrote \(package.path).")
        }
    }
}

/// The last tenth of progress printed, so a run prints about ten lines.
private final class LastPrinted: @unchecked Sendable {
    private let lock = NSLock()
    private var tenth = -1

    func advance(to next: Int) -> Bool {
        lock.withLock {
            guard next > tenth else { return false }
            tenth = next
            return true
        }
    }
}
