import AtelierCore
import Observation
import RoomPlan
import SwiftUI
import UIKit

@main
struct PhoneCaptureApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

/// Runs one RoomPlan scan at a time and exports the result as `CapturedRoom` JSON and parametric USDZ.
@MainActor
@Observable
final class PhoneCaptureModel {
    enum Phase: Equatable {
        case idle
        case scanning
        case processing
        case finished
    }

    struct Export: Equatable {
        /// The `CapturedRoom` JSON the Mac reads, unless writing it failed.
        var json: URL?
        /// The parametric USDZ model, unless its export failed.
        var usdz: URL?
        /// What the `RoomPlanCapture` mirror and `RoomPlanExtractor` made of the JSON, when it was written.
        var check: String?
        /// Which of the two files were saved, and why any failed.
        var status: String
    }

    var phase = Phase.idle
    private(set) var lastExport: Export?
    /// The last processed room while any of its files failed to save, so Retry export can try again without a new
    /// scan. Start scan discards it.
    private(set) var unsavedRoom: (room: CapturedRoom, date: Date)?
    var notice: String?
    /// The live capture view, so Done can stop its session.
    @ObservationIgnored weak var captureView: RoomCaptureView?

    func startScan() {
        notice = nil
        unsavedRoom = nil
        phase = .scanning
    }

    /// Stops scanning; RoomPlan then processes the scan and calls `finish`.
    func done() {
        phase = .processing
        captureView?.captureSession.stop()
    }

    func cancel() {
        captureView?.captureSession.stop()
        phase = .idle
    }

    /// RoomPlan could not process the scan: say why and go back to the start screen so the owner can scan again.
    func fail(_ errorText: String) {
        guard phase != .idle else { return }
        notice = "The scan could not be processed: \(errorText) Press Start scan to try again."
        phase = .idle
    }

    func finish(_ room: CapturedRoom?, errorText: String?) {
        guard phase != .idle else { return }
        guard let room else {
            notice = "RoomPlan did not produce a room: \(errorText ?? "no error given")"
            phase = .idle
            return
        }
        if let errorText {
            notice = "RoomPlan reported: \(errorText)"
        }
        save(room, date: Date())
        phase = .finished
    }

    /// Tries both files again for the room whose export failed.
    func retryExport() {
        guard let unsavedRoom else { return }
        save(unsavedRoom.room, date: unsavedRoom.date)
    }

    /// Writes the JSON and the USDZ model independently, so either can succeed without the other, and keeps the room
    /// in memory while either failed.
    private func save(_ room: CapturedRoom, date: Date) {
        var json: URL?
        var usdz: URL?
        var check: String?
        var problems: [String] = []
        do {
            let url = try CaptureFiles.url(prefix: "roomplan", date: date, extension: "json")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(room)
            try Self.removeExisting(url)
            try data.write(to: url, options: .atomic)
            json = url
            check = ExtractionCheck.summary {
                let capture = try ContractCoding.decoder.decode(RoomPlanCapture.self, from: data)
                return try RoomPlanExtractor(capturedAt: date).extract(capture, name: "Check")
            }
        } catch {
            problems.append("the JSON failed: \(error.localizedDescription)")
        }
        do {
            let url = try CaptureFiles.url(prefix: "roomplan", date: date, extension: "usdz")
            try Self.removeExisting(url)
            try room.export(to: url, exportOptions: .parametric)
            usdz = url
        } catch {
            problems.append("the USDZ model failed: \(error.localizedDescription)")
        }
        let status =
            switch (json, usdz) {
            case (.some, .some): "Saved the JSON and the USDZ model."
            case (.some, nil): "Saved the JSON, which is what the Mac reads; " + problems.joined(separator: "; ") + "."
            case (nil, .some): "Saved only the USDZ model; " + problems.joined(separator: "; ") + "."
            case (nil, nil): "Saved nothing; " + problems.joined(separator: "; ") + "."
            }
        lastExport = Export(json: json, usdz: usdz, check: check, status: status)
        unsavedRoom = problems.isEmpty ? nil : (room, date)
    }

    /// Deletes a file left at `url` by an earlier attempt, so a partial file from a failed export cannot block Retry
    /// export, which writes to the same names.
    private static func removeExisting(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}

struct ContentView: View {
    @State private var model = PhoneCaptureModel()

    var body: some View {
        switch model.phase {
        case .scanning, .processing:
            RoomCaptureContainer(model: model)
                .ignoresSafeArea()
                .overlay(alignment: .bottom) {
                    HStack {
                        Button("Cancel", role: .cancel) { model.cancel() }
                        Spacer()
                        if model.phase == .processing {
                            ProgressView("Processing")
                        } else {
                            Button("Done") { model.done() }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                    .padding()
                    .background(.regularMaterial)
                }
        case .idle, .finished:
            NavigationStack {
                Form {
                    Section {
                        if RoomCaptureSession.isSupported {
                            Text(
                                "Lights on, doors closed or fully open. Walk the perimeter slowly, pointing at every "
                                    + "corner and from floor to ceiling. Press Done when the outline is complete.")
                            Button("Start scan") { model.startScan() }
                                .buttonStyle(.borderedProminent)
                        } else {
                            Text("RoomPlan is not supported on this device. It needs an iPhone or iPad with LiDAR.")
                        }
                        if let notice = model.notice {
                            Text(notice).foregroundStyle(.orange)
                        }
                    }
                    if let export = model.lastExport {
                        Section("Last export") {
                            if let json = export.json {
                                Text(json.lastPathComponent)
                            }
                            Text(export.status)
                                .foregroundStyle(model.unsavedRoom == nil ? Color.primary : Color.orange)
                            if model.unsavedRoom != nil {
                                Button("Retry export") { model.retryExport() }
                                    .buttonStyle(.borderedProminent)
                                Text("The scanned room stays in memory until you press Retry export or Start scan.")
                                    .foregroundStyle(.secondary)
                            }
                            if let check = export.check {
                                Text(check)
                            }
                            let files = [export.json, export.usdz].compactMap { $0 }
                            if !files.isEmpty {
                                ShareLink(items: files) {
                                    Label(
                                        files.count == 2
                                            ? "Share JSON and USDZ (AirDrop to the Mac)" : "Share (AirDrop to the Mac)",
                                        systemImage: "square.and.arrow.up")
                                }
                            }
                            Text("Also in the Files app: On My iPhone > Drawing Room Capture.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .navigationTitle("Drawing Room Capture")
            }
        }
    }
}

/// `RoomCaptureView` in SwiftUI. It starts a scan when it appears; its coordinator hands the processed room back.
struct RoomCaptureContainer: UIViewRepresentable {
    let model: PhoneCaptureModel

    func makeCoordinator() -> CaptureCoordinator {
        CaptureCoordinator(model: model)
    }

    func makeUIView(context: Context) -> RoomCaptureView {
        let view = RoomCaptureView(frame: .zero)
        view.delegate = context.coordinator
        model.captureView = view
        view.captureSession.run(configuration: RoomCaptureSession.Configuration())
        return view
    }

    func updateUIView(_ view: RoomCaptureView, context: Context) {}
}

/// `RoomCaptureViewDelegate` requires `NSCoding`; this delegate is never archived.
final class CaptureCoordinator: NSObject, RoomCaptureViewDelegate {
    let model: PhoneCaptureModel

    init(model: PhoneCaptureModel) {
        self.model = model
    }

    required init?(coder: NSCoder) {
        nil
    }

    func encode(with coder: NSCoder) {}

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: (any Error)?) -> Bool {
        guard let error else { return true }
        let errorText = error.localizedDescription
        Task { @MainActor [model] in
            model.fail(errorText)
        }
        return false
    }

    func captureView(didPresent processedResult: CapturedRoom, error: (any Error)?) {
        let errorText = error?.localizedDescription
        Task { @MainActor [model] in
            model.finish(processedResult, errorText: errorText)
        }
    }
}
