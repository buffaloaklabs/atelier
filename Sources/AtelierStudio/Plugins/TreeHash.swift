import AtelierCore
import Foundation

/// A folder's identity (decision 915): SHA-256 over every entry's relative path and bytes, in path order, each framed by
/// its length so no two different trees share an input. A change to a byte, a name or the set of files changes it.
public enum TreeHash {
    /// The hash of `folder` as 64 lowercase hexadecimal characters. A link or special file throws.
    public static func of(_ folder: URL) throws -> String {
        let fileManager = FileManager.default
        let root = folder.standardizedFileURL.path
        guard
            let enumerator = fileManager.enumerator(
                at: folder.standardizedFileURL,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
        else { throw PluginInstallError.notADirectory(root) }
        var entries: [(path: String, url: URL, isDirectory: Bool)] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            let relative = String(url.standardizedFileURL.path.dropFirst(root.count + 1))
            if values.isSymbolicLink == true { throw PluginInstallError.notAPlainFile(relative) }
            if values.isDirectory == true {
                entries.append((relative, url, true))
            } else if values.isRegularFile == true {
                entries.append((relative, url, false))
            } else {
                throw PluginInstallError.notAPlainFile(relative)
            }
        }
        entries.sort { Array($0.path.utf8).lexicographicallyPrecedes(Array($1.path.utf8)) }
        var input = Data()
        func frame(_ bytes: Data) {
            var length = UInt64(bytes.count).bigEndian
            input.append(Data(bytes: &length, count: 8))
            input.append(bytes)
        }
        for entry in entries {
            input.append(entry.isDirectory ? 0x44 : 0x46)
            frame(Data(entry.path.utf8))
            frame(entry.isDirectory ? Data() : try Data(contentsOf: entry.url))
        }
        return SHA256Digest.hex(of: input)
    }
}
