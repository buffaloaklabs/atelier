import Foundation
import Testing

@testable import AtelierCore

/// The meshes file's device poses and mesh updates: optional, carried through `ContractCoding`, never read by
/// extraction. All data here is made up.
struct VisionCaptureBundleTests {
    /// A synthetic capture of a fixture room, as the main file holds it.
    private func mainBundle() throws -> VisionCaptureBundle {
        SyntheticCapture.visionBundle(
            from: try fixtureRoom("living-rect"), worldFromRoom: awkwardPlacement, noise: .clean, seed: 1)
    }

    /// A made-up headset path: walking along x at 1.6 m eye height, turning slowly, losing tracking once.
    private static let poses: [VisionCaptureBundle.DevicePoseRecord] = (0..<45).map { index in
        let time = 5_021.25 + Double(index) / 30
        let angle = Double(index) * 0.02
        let transform = Transform4(
            xAxis: (cos(angle), 0, -sin(angle)), yAxis: (0, 1, 0), origin: (0.1 * Double(index), 1.6, -0.5))
        return VisionCaptureBundle.DevicePoseRecord(
            timestamp: time, worldFromAnchor: transform.values, isTracked: index != 17)
    }

    /// A made-up mesh anchor's life: added, updated, removed.
    private static let updates: [VisionCaptureBundle.MeshUpdateRecord] = {
        let id = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
        func mesh(_ lift: Double) -> VisionCaptureBundle.MeshRecord {
            VisionCaptureBundle.MeshRecord(
                id: id, worldFromAnchor: Transform4(xAxis: (1, 0, 0), yAxis: (0, 1, 0), origin: (2, lift, 3)).values,
                vertices: [[0, 0, 0], [0.5, 0, 0], [0, 0.5, 0.25]], triangleIndices: [0, 1, 2],
                faceClassifications: [1])
        }
        return [
            .init(anchorID: id, event: .added, timestamp: 5_021.5, mesh: mesh(0)),
            .init(anchorID: id, event: .updated, timestamp: 5_023.75, mesh: mesh(0.01)),
            .init(anchorID: id, event: .removed, timestamp: 5_024.0, mesh: nil),
        ]
    }()

    private func meshesBundle() throws -> VisionCaptureBundle {
        var bundle = try mainBundle()
        bundle.meshes = [Self.updates[1].mesh!]
        bundle.devicePoses = Self.poses
        bundle.meshUpdates = Self.updates
        return bundle
    }

    @Test func mainFileLeavesTheNewFieldsOutAndDecodesWithoutThem() throws {
        let data = try ContractCoding.encoder.encode(try mainBundle())
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("devicePoses"))
        #expect(!text.contains("meshUpdates"))
        let decoded = try ContractCoding.decoder.decode(VisionCaptureBundle.self, from: data)
        #expect(decoded.devicePoses == nil)
        #expect(decoded.meshUpdates == nil)
        #expect(decoded == (try mainBundle()))
    }

    @Test func decodesHandWrittenFieldsWithTheirValues() throws {
        let json = """
            {"capturedAt": "2026-09-30T12:00:00.000Z", "deviceModel": "RealityDevice (visionOS 27.0)",
             "roomAnchors": [], "planes": [], "schemaVersion": 1,
             "devicePoses": [{"timestamp": 812.5, "isTracked": false,
                              "worldFromAnchor": [1,0,0,0, 0,1,0,0, 0,0,1,0, 0.25,1.5,-2,1]}],
             "meshUpdates": [{"anchorID": "A", "event": "updated", "timestamp": 813.0,
                              "mesh": {"id": "A", "worldFromAnchor": [1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1],
                                       "vertices": [[0,0,0],[1,0,0],[0,1,0]], "triangleIndices": [0,1,2]}},
                             {"anchorID": "A", "event": "removed", "timestamp": 815.0}]}
            """
        let bundle = try ContractCoding.decoder.decode(VisionCaptureBundle.self, from: Data(json.utf8))
        let pose = try #require(bundle.devicePoses?.first)
        #expect(pose.timestamp == 812.5)
        #expect(!pose.isTracked)
        #expect(Array(pose.worldFromAnchor[12...14]) == [0.25, 1.5, -2])
        #expect(bundle.meshUpdates?.map(\.event) == [.updated, .removed])
        #expect(bundle.meshUpdates?.first?.mesh?.vertices.count == 3)
        #expect(bundle.meshUpdates?.last?.mesh == nil)
        #expect(bundle.meshes == nil)
    }

    @Test func roundTripKeepsPosesAndUpdates() throws {
        let bundle = try meshesBundle()
        let decoded = try ContractCoding.decoder.decode(
            VisionCaptureBundle.self, from: try ContractCoding.encoder.encode(bundle))
        #expect(decoded == bundle)
        #expect(decoded.devicePoses?.count == 45)
        #expect(decoded.meshUpdates == Self.updates)
    }

    @Test func extractionIgnoresPosesAndUpdates() throws {
        let extractor = VisionCaptureExtractor()
        let plain = try extractor.extract(try mainBundle(), name: "Check")
        let full = try extractor.extract(try meshesBundle(), name: "Check")
        #expect(try ContractCoding.encoder.encode(plain.room) == ContractCoding.encoder.encode(full.room))
        #expect(try ContractCoding.encoder.encode(plain.log) == ContractCoding.encoder.encode(full.log))
    }

    @Test(arguments: [false, true])
    func writeCompactMatchesEncodingTheWholeBundle(empty: Bool) throws {
        var bundle = try meshesBundle()
        if empty {
            bundle.devicePoses = []
            bundle.meshUpdates = []
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("vision-test-meshes.json")

        var skeleton = bundle
        skeleton.devicePoses = nil
        skeleton.meshUpdates = nil
        try skeleton.writeCompact(
            to: url, devicePoses: bundle.devicePoses!.lazy.map { $0 }, meshUpdates: bundle.meshUpdates!)

        let written = try Data(contentsOf: url)
        #expect(written == (try VisionCaptureBundle.compactEncoder.encode(bundle)))
        #expect(try ContractCoding.decoder.decode(VisionCaptureBundle.self, from: written) == bundle)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(leftovers == ["vision-test-meshes.json"])

        // Writing again replaces the file rather than failing.
        try skeleton.writeCompact(to: url, devicePoses: [], meshUpdates: [])
        let replaced = try ContractCoding.decoder.decode(VisionCaptureBundle.self, from: try Data(contentsOf: url))
        #expect(replaced.devicePoses == [])
    }
}

/// The capture app's throttle on logged mesh updates. Updates are strings naming themselves.
struct MeshUpdateThrottleTests {
    @Test func logsTheFirstUpdateAndHoldsTheLatestInsideTheWindow() {
        var throttle = MeshUpdateThrottle<String, String>(interval: 2)
        #expect(throttle.changed("a-added", for: "a", at: 10.0) == ["a-added"])
        #expect(throttle.changed("a-1", for: "a", at: 10.5) == [])
        #expect(throttle.changed("a-2", for: "a", at: 11.0) == [])
        #expect(throttle.due(at: 11.9) == [])
        #expect(throttle.due(at: 12.0) == ["a-2"])
        #expect(!throttle.hasPending)
        // The window restarts when the held update is logged.
        #expect(throttle.changed("a-3", for: "a", at: 13.0) == [])
        #expect(throttle.changed("a-4", for: "a", at: 14.5) == ["a-4"])
        #expect(!throttle.hasPending)
    }

    @Test func anchorsHaveTheirOwnWindows() {
        var throttle = MeshUpdateThrottle<String, String>(interval: 2)
        #expect(throttle.changed("a-added", for: "a", at: 10.0) == ["a-added"])
        #expect(throttle.changed("b-added", for: "b", at: 10.1) == ["b-added"])
        #expect(throttle.changed("a-1", for: "a", at: 11.0) == [])
        #expect(throttle.changed("b-1", for: "b", at: 11.5) == [])
        #expect(throttle.due(at: 12.05) == ["a-1"])
        #expect(throttle.due(at: 12.1) == ["b-1"])
    }

    @Test func removalLogsTheHeldStateFirstAndAlways() {
        var throttle = MeshUpdateThrottle<String, String>(interval: 2)
        _ = throttle.changed("a-added", for: "a", at: 10.0)
        _ = throttle.changed("a-1", for: "a", at: 10.5)
        #expect(throttle.removed("a-removed", for: "a") == ["a-1", "a-removed"])
        #expect(throttle.removed("a-removed-again", for: "a") == ["a-removed-again"])
        // An anchor that comes back starts afresh.
        #expect(throttle.changed("a-back", for: "a", at: 10.6) == ["a-back"])
    }

    @Test func flushAllLogsEveryFinalState() {
        var throttle = MeshUpdateThrottle<String, String>(interval: 2)
        _ = throttle.changed("a-added", for: "a", at: 10.0)
        _ = throttle.changed("b-added", for: "b", at: 10.0)
        _ = throttle.changed("a-1", for: "a", at: 10.2)
        _ = throttle.changed("b-1", for: "b", at: 10.3)
        #expect(Set(throttle.flushAll(at: 10.4)) == ["a-1", "b-1"])
        #expect(throttle.flushAll(at: 10.5) == [])
        #expect(throttle.changed("a-2", for: "a", at: 11.0) == [])
    }
}
