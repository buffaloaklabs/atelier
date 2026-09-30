import Foundation

extension VisionCaptureBundle {
    /// The encoder for the meshes file: `ContractCoding.encoder` without pretty printing, since the file is large and
    /// read by programs.
    public static var compactEncoder: JSONEncoder {
        let encoder = ContractCoding.encoder
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Writes the bundle to `url` as compact JSON with its device poses and mesh updates taken from the two sequences,
    /// one element at a time, in place of `devicePoses` and `meshUpdates`, which are ignored.
    ///
    /// The bytes are exactly those `compactEncoder` writes for the bundle holding the two arrays, but only one element
    /// is encoded at a time, so a long capture's mesh-update log never needs a whole second copy in memory, as text or
    /// as records. The file is written beside `url` and renamed into place, so `url` never holds half a file.
    public func writeCompact(
        to url: URL,
        devicePoses: some Sequence<DevicePoseRecord>,
        meshUpdates: some Sequence<MeshUpdateRecord>
    ) throws {
        let encoder = Self.compactEncoder
        var skeleton = self
        skeleton.devicePoses = []
        skeleton.meshUpdates = []
        let document = try encoder.encode(skeleton)
        // A key cannot occur inside a JSON string, whose quotes are escaped, so the first match is the key itself.
        guard let poses = document.range(of: Data(#""devicePoses":[]"#.utf8)),
            let updates = document.range(of: Data(#""meshUpdates":[]"#.utf8)), poses.upperBound <= updates.lowerBound
        else {
            throw CocoaError(.coderInvalidValue)
        }

        let partial = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).partial")
        guard FileManager.default.createFile(atPath: partial.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: partial.path])
        }
        do {
            let handle = try FileHandle(forWritingTo: partial)
            defer { try? handle.close() }
            var buffer = Data()
            func write(_ bytes: some DataProtocol) throws {
                buffer.append(contentsOf: bytes)
                if buffer.count >= 1 << 20 {
                    try handle.write(contentsOf: buffer)
                    buffer.removeAll(keepingCapacity: true)
                }
            }
            func writeElements<Element: Encodable>(_ elements: some Sequence<Element>) throws {
                var first = true
                for element in elements {
                    if !first { try write(Data(",".utf8)) }
                    first = false
                    try write(encoder.encode(element))
                }
            }
            // Everything up to and including each array's `[`, then its elements, then from its `]` on.
            try write(document[document.startIndex..<(poses.upperBound - 1)])
            try writeElements(devicePoses)
            try write(document[(poses.upperBound - 1)..<(updates.upperBound - 1)])
            try writeElements(meshUpdates)
            try write(document[(updates.upperBound - 1)..<document.endIndex])
            try handle.write(contentsOf: buffer)
            try handle.synchronize()
            try handle.close()
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: partial)
            } else {
                try FileManager.default.moveItem(at: partial, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }
}
