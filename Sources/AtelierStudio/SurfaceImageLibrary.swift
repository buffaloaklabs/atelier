import AtelierCore
import Foundation

/// Where an image comes from when a person enters one (decision 822): a dropped or chosen file, or bytes pasted from
/// the clipboard, with the clipboard's file name when it has one.
public enum SurfaceImageSource: Sendable, Equatable {
    case file(URL)
    case data(Data, name: String?)

    /// The name a message gives the image: the file's name, the clipboard's, else "The pasted image".
    public var displayName: String {
        switch self {
        case .file(let url): url.lastPathComponent
        case .data(_, let name): name ?? "The pasted image"
        }
    }

    /// The file name without its extension, when the source has one: what a rug piece made from it is named.
    public var baseName: String? {
        let name: String? =
            switch self {
            case .file(let url): url.lastPathComponent
            case .data(_, let name): name
            }
        guard let name else { return nil }
        let base = (name as NSString).deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? nil : base
    }
}

/// An image ready to store: re-encoded upright as PNG or JPEG, reduced, without metadata (decision 823).
public struct PreparedSurfaceImage: Sendable, Equatable {
    public var bytes: Data
    public var fileExtension: SurfaceImage.FileExtension
    public var pixelWidth: Int
    public var pixelHeight: Int

    public init(bytes: Data, fileExtension: SurfaceImage.FileExtension, pixelWidth: Int, pixelHeight: Int) {
        self.bytes = bytes
        self.fileExtension = fileExtension
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

/// The seam an image is decoded, turned upright, reduced and re-encoded behind (decision 822), so `AtelierStudio`
/// imports no ImageIO: the app sets `AtelierStudioUI`'s `SurfaceImagePreparer`, and tests a stand-in.
public protocol SurfaceImagePreparing: Sendable {
    /// Asynchronous so a stand-in can wait without blocking a thread (decision 1507); the live one reads and encodes in
    /// one step, so call it off the main actor.
    func prepare(_ source: SurfaceImageSource) async throws(SurfaceImageError) -> PreparedSurfaceImage
}

/// A preparer that gives back what it was given, or throws it.
public struct StandInSurfaceImagePreparer: SurfaceImagePreparing {
    public var result: Result<PreparedSurfaceImage, SurfaceImageError>

    public init(result: Result<PreparedSurfaceImage, SurfaceImageError>) {
        self.result = result
    }

    public func prepare(_ source: SurfaceImageSource) throws(SurfaceImageError) -> PreparedSurfaceImage {
        try result.get()
    }
}

/// Why an image could not be entered, in words that name the file.
public enum SurfaceImageError: Error, Sendable, Equatable, CustomStringConvertible {
    case unreadable(name: String, reason: String)
    case notAnImage(name: String)
    case tooLarge(name: String, bytes: Int)
    /// More pixels than `SurfaceImageLibrary.maximumSourcePixels`, refused before it is decoded.
    case tooManyPixels(name: String, width: Int, height: Int)
    case unwritable(path: String, reason: String)
    /// The house's folder was moved or renamed since it was opened (decision 1936).
    case house(HouseError)

    public var description: String {
        switch self {
        case .house(let error): error.description
        case .unreadable(let name, let reason): "\(name) can't be read: \(reason)"
        case .notAnImage(let name): "\(name) isn't an image Drawing Room can read."
        case .tooLarge(let name, let bytes):
            "\(name) is \(bytes / (1024 * 1024)) MB, larger than the \(SurfaceImageLibrary.maximumSourceBytes / (1024 * 1024)) MB "
                + "an image may be."
        case .tooManyPixels(let name, let width, let height):
            "\(name) is \(width) × \(height) pixels, more than the \(SurfaceImageLibrary.maximumSourcePixels / 1_000_000) "
                + "megapixels an image may be."
        case .unwritable(let path, let reason): "The image couldn't be saved at \(path): \(reason)"
        }
    }
}

/// Why a stored image's file cannot be read.
public enum SurfaceImageProblem: Error, Sendable, Equatable, CustomStringConvertible {
    /// Not in `images/`: another Mac added it and it has not downloaded yet, or it was deleted.
    case missing(fileName: String)
    /// `images/` or the file is a link or not a regular file.
    case notAFile(fileName: String)
    /// The file is there but does not decode as an image, or is larger than an image may be.
    case notAnImage(fileName: String)

    public var description: String {
        switch self {
        case .missing(let fileName): "The image \(fileName) is not on \(ThisDevice.name) yet."
        case .notAFile(let fileName): "The image \(fileName) is not a regular file in the house's images folder."
        case .notAnImage(let fileName): "The image \(fileName) can't be read as an image."
        }
    }
}

/// The house's images: `<house>/images/<sha256>.<ext>` (decision 822). Content-addressed, so the same image entered
/// twice is stored once; written through a hidden temporary file in `images/` and a rename inside the house's
/// coordinator, as the piece catalog's models are. An image no room, layout or piece names is left in place.
///
/// An image is only ever read from `images/<fileName>`, when `images/` is a real directory (not a symbolic link) and
/// the file itself, not followed through a link, is a regular file, as `PieceCatalog.modelURL(for:)` checks a model.
public struct SurfaceImageLibrary: Sendable {
    /// The largest source file a preparer reads before decoding: 200 MiB.
    /// The most pixels an entered image may have, read from its header before it is decoded (decision 823), so a
    /// small file that would decode to gigabytes is refused first.
    public static let maximumSourcePixels = 100_000_000
    public static let maximumSourceBytes = 200 * 1024 * 1024
    static let folderName = "images"

    /// The `images/` folder.
    public let url: URL
    /// What every write runs inside: the house's, so a shared house never uploads half an image.
    public let coordinator: any FileCoordinating
    /// The house the folder is in, which must still be where it was opened for an image to be stored (decision 1936);
    /// `nil` for a folder given directly.
    private let house: House?

    /// The images of `house`, written through the house's coordinator.
    public init(house: House) {
        self.house = house
        url = house.url.appending(path: SurfaceImageLibrary.folderName)
        coordinator = house.coordinator
    }

    /// An `images/` folder given directly, as `atelier export usdz --images` gives it.
    public init(url: URL, coordinator: any FileCoordinating = UncoordinatedFiles()) {
        house = nil
        self.url = url
        self.coordinator = coordinator
    }

    /// Stores `prepared` as `images/<digest>.<ext>`, unless a file of that name is already there, and names it.
    public func store(_ prepared: PreparedSurfaceImage) throws(SurfaceImageError) -> SurfaceImage {
        let image = SurfaceImage(digest: SHA256Digest.hex(of: prepared.bytes), fileExtension: prepared.fileExtension)
        let target = url.appending(path: image.fileName)
        if let house {
            do throws(HouseError) { try house.checkFolder() } catch { throw .house(error) }
        }
        switch PieceCatalog.FileKind.of(url) {
        case .directory: break
        case .missing: try createFolder()
        case .regular, .other: throw .unwritable(path: url.path, reason: "images/ is not a real folder")
        }
        if PieceCatalog.FileKind.of(target) == .regular { return image }
        let temporary = url.appending(path: ".\(image.fileName).\(UUID().uuidString).tmp")
        do {
            try prepared.bytes.write(to: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw .unwritable(path: target.path, reason: error.localizedDescription)
        }
        var failure: SurfaceImageError?
        do {
            try coordinator.coordinateWriting(at: target) { _ in
                if rename(temporary.path, target.path) != 0 {
                    failure = .unwritable(path: target.path, reason: String(cString: strerror(errno)))
                }
            }
        } catch {
            failure = .unwritable(path: target.path, reason: error.localizedDescription)
        }
        if let failure {
            try? FileManager.default.removeItem(at: temporary)
            throw failure
        }
        return image
    }

    /// Creates `images/`: in a house, never the house's own folder.
    private func createFolder() throws(SurfaceImageError) {
        if let house {
            do throws(HouseError) {
                try house.createFolder([SurfaceImageLibrary.folderName])
            } catch {
                throw .house(error)
            }
            return
        }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw .unwritable(path: url.path, reason: error.localizedDescription)
        }
    }

    /// The image's file, checked: only `images/<fileName>`, `images/` a real directory and the file a regular file.
    public func fileURL(for image: SurfaceImage) -> Result<URL, SurfaceImageProblem> {
        switch PieceCatalog.FileKind.of(url) {
        case .missing: return .failure(.missing(fileName: image.fileName))
        case .directory: break
        case .regular, .other: return .failure(.notAFile(fileName: SurfaceImageLibrary.folderName))
        }
        let file = url.appending(path: image.fileName)
        switch PieceCatalog.FileKind.of(file) {
        case .missing: return .failure(.missing(fileName: image.fileName))
        case .regular: return .success(file)
        case .directory, .other: return .failure(.notAFile(fileName: image.fileName))
        }
    }

    /// A stored image's pixels: its file checked by `fileURL(for:)`, read up to the largest an image may be, decoded.
    public func pixels(
        of image: SurfaceImage, coder: any SwatchImageCoding
    ) -> Result<SwatchImage, SurfaceImageProblem> {
        let file: URL
        switch fileURL(for: image) {
        case .success(let found): file = found
        case .failure(let problem): return .failure(problem)
        }
        let maximum = SurfaceImageLibrary.maximumSourceBytes
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            return .failure(.missing(fileName: image.fileName))
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maximum + 1), data.count <= maximum,
            let pixels = coder.decode(data)
        else { return .failure(.notAnImage(fileName: image.fileName)) }
        return .success(pixels)
    }
}
