import AVFAudio
import Foundation
import Observation
import Speech

/// Turns what the owner says into words on this Vision Pro (decision 2115). The sound is neither kept nor sent; only the
/// words go to `PieceChanging`, which decides when a sentence is over. The app's one file that opens the microphone.
@Observable @MainActor
final class SpeechReader {
    static let refused =
        "Drawing Room may not use the microphone. Allow it in Settings, or choose Type."
    static let unavailable = "Speech cannot be read on this Vision Pro now. Choose Type instead."
    static let preparing = "Getting ready to listen…"

    /// Why nothing is heard, or that it is not ready yet.
    private(set) var problem: String?
    private var locale: Locale?
    private var usesDictation = false
    private var work: Task<Void, Never>?
    private var run = 0
    /// Turns the microphone off.
    private var quiet: (() -> Void)?

    /// Asks for the microphone and fetches the language's model, on opening Change Pieces, so the first sentence does
    /// not wait for it.
    func prepare() async {
        guard locale == nil else { return }
        problem = Self.preparing
        guard await AVAudioApplication.requestRecordPermission() else {
            problem = Self.refused
            return
        }
        if SpeechTranscriber.isAvailable,
            let found = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current),
            await Self.install(SpeechTranscriber(locale: found, preset: .progressiveTranscription))
        {
            locale = found
        } else if let found = await DictationTranscriber.supportedLocale(equivalentTo: Locale.current),
            await Self.install(DictationTranscriber(locale: found, preset: .progressiveShortDictation))
        {
            locale = found
            usesDictation = true
        }
        problem = locale == nil ? Self.unavailable : nil
    }

    private static func install(_ module: any SpeechModule) async -> Bool {
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                try await request.downloadAndInstall()
            }
            return true
        } catch {
            return false
        }
    }

    /// Listens until `stop`, telling `began` once it does and `hear` the whole sentence so far each time it grows.
    func listen(began: @escaping @MainActor () -> Void, hear: @escaping @MainActor (String) -> Void) {
        stop()
        run += 1
        let this = run
        let before = work
        work = Task {
            // The one before ends the audio session as it goes, so this one starts its own after.
            await before?.value
            await prepare()
            guard let locale, !Task.isCancelled else { return }
            do {
                if usesDictation {
                    let reader = DictationTranscriber(locale: locale, preset: .progressiveShortDictation)
                    try await read(
                        reader, results: reader.results, text: { ($0.text, $0.isFinal) }, began: began, hear: hear)
                } else {
                    let reader = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
                    try await read(
                        reader, results: reader.results, text: { ($0.text, $0.isFinal) }, began: began, hear: hear)
                }
            } catch is CancellationError {
            } catch {
                // One that was stopped ends in whatever way the analyzer has.
                if run == this, !Task.isCancelled { problem = Self.unavailable }
            }
        }
    }

    func stop() {
        work?.cancel()
        // The microphone is off at once, whatever the reader is still doing.
        quiet?()
        quiet = nil
    }

    private func read<Results: AsyncSequence & Sendable>(
        _ module: any SpeechModule, results: Results, text: (Results.Element) -> (AttributedString, Bool),
        began: @MainActor () -> Void, hear: @MainActor (String) -> Void
    ) async throws {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw SpeechProblem.noFormat
        }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers])
        try session.setActive(true)
        let engine = AVAudioEngine()
        let (inputs, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        try Self.tap(engine, into: format, feed: feed)
        let analyzer = SpeechAnalyzer(modules: [module])
        let quiet = {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            feed.finish()
            Task { await analyzer.cancelAndFinishNow() }
        }
        self.quiet = { quiet() }
        defer {
            quiet()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
        engine.prepare()
        try engine.start()
        try await analyzer.start(inputSequence: inputs)
        try Task.checkCancellation()
        problem = nil
        began()
        var settled = ""
        for try await result in results {
            try Task.checkCancellation()
            let (words, isFinal) = text(result)
            let said = settled + String(words.characters)
            if isFinal { settled = said }
            hear(said)
        }
    }

    private enum SpeechProblem: Error {
        case noFormat
    }

    /// Not of the main actor: the tap's block runs on the audio thread.
    private nonisolated static func tap(
        _ engine: AVAudioEngine, into format: AVAudioFormat, feed: AsyncStream<AnalyzerInput>.Continuation
    ) throws {
        let input = engine.inputNode
        let natural = input.outputFormat(forBus: 0)
        guard natural.sampleRate > 0, let converter = AVAudioConverter(from: natural, to: format) else {
            throw SpeechProblem.noFormat
        }
        converter.primeMethod = .none
        // A tenth of a second at a time, the least a tap gives.
        let size = AVAudioFrameCount(natural.sampleRate / 10)
        try input.installAudioTap(onBus: 0, bufferSize: size, format: natural) { heard, _ in
            let buffer = AVAudioPCMBuffer(copying: heard)
            let frames = AVAudioFrameCount(
                (Double(buffer.frameLength) * format.sampleRate / natural.sampleRate).rounded(.up))
            guard frames > 0, let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
            nonisolated(unsafe) var next: AVAudioPCMBuffer? = buffer
            var problem: NSError?
            converter.convert(to: converted, error: &problem) { _, status in
                defer { next = nil }
                status.pointee = next == nil ? .noDataNow : .haveData
                return next
            }
            if problem == nil, converted.frameLength > 0 { feed.yield(AnalyzerInput(buffer: converted)) }
        }
    }
}
