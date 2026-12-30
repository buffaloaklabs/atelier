import AtelierVisionKit
import DrawingRoomLink
import Foundation
import SwiftUI
import UIKit

/// Drawing Room for Vision Pro (decision 528): a status window, and the room, opened as a mixed immersive space.
@main
struct DrawingRoomVisionApp: App {
    @State private var model: HeadsetModel
    @State private var tracking = RoomTracking()
    @State private var pieceTracking = PieceTracking()
    @State private var speech = SpeechReader()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let support = URL.applicationSupportDirectory.appending(path: "DrawingRoom")
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        _model = State(
            initialValue: HeadsetModel(
                identity: HeadsetIdentity.advert(in: support, name: UIDevice.current.name),
                sessionListener: NetworkLinkListener(), pairingListener: NetworkLinkListener(),
                keys: KeychainLinkKeyStore.headset,
                // The models' cache lives in Caches (decision 525); the system may empty it, and the Mac sends again.
                cacheFolder: URL.cachesDirectory.appending(path: "DrawingRoomModels"),
                // A scene's images have a cache of their own beside it (decision 843).
                imageCacheFolder: URL.cachesDirectory.appending(path: "DrawingRoomImages"),
                supportFolder: support, random: { UInt64.random(in: 0...UInt64.max) }))
    }

    var body: some Scene {
        WindowGroup {
            StatusWindow(model: model, tracking: tracking)
                .task { await model.start() }
                .onChange(of: scenePhase) { _, phase in
                    // Coming back to the foreground starts a listener that failed meanwhile (decision 532).
                    if phase == .active { Task { await model.start() } }
                }
        }
        .defaultSize(width: 520, height: 560)

        WindowGroup(id: ChangeTypingWindow.windowID) {
            ChangeTypingWindow(model: model)
        }
        .defaultSize(width: 520, height: 240)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        ImmersiveSpace(id: RoomImmersiveView.spaceID) {
            RoomImmersiveView(model: model, tracking: tracking, pieceTracking: pieceTracking, speech: speech)
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
    }
}
