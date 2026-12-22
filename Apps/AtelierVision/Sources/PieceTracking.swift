import ARKit
import AtelierVisionKit
import Foundation
import Observation
import simd

/// Hand tracking while pieces are placed: each tracked hand's thumb tip and index fingertip, in the world, handed to
/// `HeadsetModel.handSample` (decision 1299). Nothing here decides what a pinch is. It has an ARKit session of its own,
/// so a refused permission never stops `RoomTracking`'s.
@Observable @MainActor
final class PieceTracking {
    /// Why the hands cannot be read, said in the placement panel; placing by eye still works.
    private(set) var problem: String?

    @ObservationIgnored private var session: ARKitSession?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []

    /// Reads the hands until `stop()`, asking for hand tracking the first time; returns once reading has started.
    /// Called again after a refusal, it looks whether the owner has allowed it since; while reading it does nothing.
    func run(model: HeadsetModel) async {
        guard session == nil else { return }
        guard HandTrackingProvider.isSupported else {
            problem = PlacementText.handsDenied
            return
        }
        let session = ARKitSession()
        let hands = HandTrackingProvider()
        self.session = session
        let status = await session.requestAuthorization(for: [.handTracking])[.handTracking]
        // Stopped, and perhaps started again, while the owner was being asked.
        guard self.session === session else { return }
        guard status == .allowed else {
            refuse()
            return
        }
        do {
            try await session.run([hands])
        } catch {
            if self.session === session { refuse() }
            return
        }
        guard self.session === session else {
            session.stop()
            return
        }
        problem = nil
        tasks = [
            Task { [weak self] in
                for await update in hands.anchorUpdates { self?.hand(update, model: model) }
            },
            Task { [weak self] in
                for await event in session.events where Self.endsReading(event) {
                    guard let self, self.session === session else { return }
                    refuse()
                    return
                }
            },
        ]
    }

    func stop() {
        for task in tasks { task.cancel() }
        tasks = []
        session?.stop()
        session = nil
        problem = nil
    }

    /// The hands cannot be read, or no longer can; the next `run(model:)` asks again.
    private func refuse() {
        stop()
        problem = PlacementText.handsDenied
    }

    /// Whether hand tracking was withdrawn, or its provider stopped, after it had started.
    private static func endsReading(_ event: ARKitSession.Event) -> Bool {
        switch event {
        case .authorizationChanged(let type, let status): type == .handTracking && status != .allowed
        case .dataProviderStateChanged(_, let state, _): state == .stopped
        @unknown default: false
        }
    }

    /// Both tips of a tracked hand, at the update's own time. A tip ARKit is not tracking gives nothing.
    private func hand(_ update: AnchorUpdate<HandAnchor>, model: HeadsetModel) {
        let anchor = update.anchor
        guard update.event != .removed, anchor.isTracked, let skeleton = anchor.handSkeleton else { return }
        let thumb = skeleton.joint(.thumbTip)
        let index = skeleton.joint(.indexFingerTip)
        guard thumb.isTracked, index.isTracked else { return }
        model.handSample(
            hand: anchor.chirality == .left ? .left : .right, thumbTip: Self.position(of: thumb, in: anchor),
            indexTip: Self.position(of: index, in: anchor), at: update.timestamp)
    }

    /// A joint's place in the world: the joint in its hand's space, then the hand in the world.
    private static func position(of joint: HandSkeleton.Joint, in anchor: HandAnchor) -> SIMD3<Double> {
        let world = anchor.originFromAnchorTransform * joint.anchorFromJointTransform
        return SIMD3(Double(world.columns.3.x), Double(world.columns.3.y), Double(world.columns.3.z))
    }
}
