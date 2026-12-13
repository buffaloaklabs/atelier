#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation

    /// The pieces' models the 3D view's export references (decision 854): each a copy `PieceModelPreview` writes, its
    /// textures carried from the material onto the texture, so SceneKit draws a generated or finished model's textures
    /// rather than plain white (decision 680). The copies live in the 3D view's temporary folder, under `models/`, one
    /// per model file as it stands, so a re-export reuses them; a model that cannot be copied is referenced as it is.
    /// Send to Vision Pro and Export USDZ… still reference the house's models, which RealityKit and Quick Look draw.
    enum Room3DModels {
        /// The subfolder of the 3D view's folder that holds the copies, which removing old exports leaves alone.
        static let folderName = "models"

        /// `models` with each file replaced by its copy in `folder`'s `models/`, written when no copy of the file as it
        /// stands (its path, size and modification date) is there yet.
        static func previewCopies(of models: [String: URL], in folder: URL) -> [String: URL] {
            let copies = folder.appending(path: folderName, directoryHint: .isDirectory)
            guard (try? FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)) != nil
            else { return models }
            var written: [URL: URL] = [:]
            return models.mapValues { source in
                if let copy = written[source] { return copy }
                let copy = previewCopy(of: source, in: copies) ?? source
                written[source] = copy
                return copy
            }
        }

        /// The copy of `source` in `copies`, written when missing; `nil` when the model cannot be read or copied.
        private static func previewCopy(of source: URL, in copies: URL) -> URL? {
            // Read from the file system each time: a `URL`'s resource values are cached on it.
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: source.path),
                let size = attributes[.size] as? Int, let modified = attributes[.modificationDate] as? Date
            else { return nil }
            let key = "\(source.standardizedFileURL.path)\n\(size)\n\(modified.timeIntervalSince1970)"
            let copy = copies.appending(path: "\(SHA256Digest.hex(of: Data(key.utf8))).usdz")
            if FileManager.default.fileExists(atPath: copy.path) { return copy }
            // Written beside and renamed into place, so an export running at the same time never reads half a copy.
            let partial = copies.appending(path: ".partial-\(UUID().uuidString).usdz")
            defer { try? FileManager.default.removeItem(at: partial) }
            guard (try? PieceModelPreview.write(modelAt: source, to: partial)) != nil,
                rename(partial.path, copy.path) == 0
            else { return nil }
            return copy
        }
    }
#endif
