import Foundation
import Synchronization

/// One separate object Vision finds in a product photo: its instance number, its box and its mask's share of the frame.
public struct PhotoSubject: Sendable, Equatable, Codable {
    /// Vision's instance number, from 1; never renumbered, so a number the owner or a model names stays the same part.
    public var number: Int
    /// The box's left edge, as a share of the upright photo's width, from its top left corner.
    public var x: Double
    /// The box's top edge, as a share of the upright photo's height.
    public var y: Double
    /// The box's width, as a share of the photo's width.
    public var width: Double
    /// The box's height, as a share of the photo's height.
    public var height: Double
    /// The mask's share of the frame, 0 to 1.
    public var share: Double

    public init(number: Int, x: Double, y: Double, width: Double, height: Double, share: Double) {
        self.number = number
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.share = share
    }

    /// Whether the point, in the same shares of the frame, lies in the box, its edges included.
    func holds(_ pointX: Double, _ pointY: Double) -> Bool {
        pointX >= x && pointX <= x + width && pointY >= y && pointY <= y + height
    }
}

/// The objects worth naming in a product photo: the largest first, at most `maximumCount`, each at least
/// `minimumShare` of the frame. A model's answer and the owner's clicks name them by `PhotoSubject.number`.
public struct PhotoSubjects: Sendable, Equatable, Codable {
    /// The smallest share of the frame an object counts at: 1%.
    public static let minimumShare = 0.01
    /// The most objects kept, the largest: nine, so each is named by one digit on the marked photo.
    public static let maximumCount = 9

    /// The objects kept, the largest first (ties by number), each with Vision's own number.
    public var subjects: [PhotoSubject]

    /// Keeps the objects at least `minimumShare` of the frame, the largest `maximumCount` of them, largest first.
    public init(_ found: [PhotoSubject]) {
        subjects = Array(
            found.filter { $0.share >= Self.minimumShare }
                .sorted { $0.share != $1.share ? $0.share > $1.share : $0.number < $1.number }
                .prefix(Self.maximumCount))
    }

    /// The objects' numbers, the largest object first.
    public var numbers: [Int] { subjects.map(\.number) }

    /// The largest object's number; `nil` when there is none.
    public var largest: Int? { subjects.first?.number }

    /// The object a click at the point names: the smallest box holding it (ties by number), else `nil`.
    public func number(at x: Double, _ y: Double) -> Int? {
        subjects.filter { $0.holds(x, y) }
            .min { left, right in
                let leftArea = left.width * left.height
                let rightArea = right.width * right.height
                return leftArea != rightArea ? leftArea < rightArea : left.number < right.number
            }?
            .number
    }

    /// The numbers in a model's answer that name an object here; the rest are dropped.
    public func kept(from answer: [Int]) -> Set<Int> {
        Set(answer).intersection(numbers)
    }
}

/// Why a photo could not be prepared.
public enum PhotoPreparationError: Error, Sendable, Equatable, CustomStringConvertible {
    /// This Mac cannot find a photo's objects.
    case unavailable
    /// The photo could not be read.
    case unreadable
    /// Nothing to cut out was found, or none of the parts asked for exists.
    case noSubjects
    /// The cut-out is under `PhotoInstructionText.minimumShortSide` on its short side.
    case tooSmall(pixels: Int)

    public var description: String {
        switch self {
        case .unavailable: "This Mac can't find the parts of a photo."
        case .unreadable: "Drawing Room couldn't read this photo."
        case .noSubjects: PhotoInstructionText.nothingFoundLine
        case .tooSmall(let pixels): PhotoInstructionText.tooSmallLine(pixels)
        }
    }
}

/// Finds a photo's separate objects and cuts chosen ones out: `VisionSubjectIsolator` in the app,
/// `StandInSubjectFinder` in tests and screenshots.
public protocol PhotoSubjectFinding: Sendable {
    /// The photo's objects; `nil` when the photo cannot be read or this Mac cannot find them.
    func subjects(in photo: URL) async -> PhotoSubjects?
    /// The photo upright with each subject outlined and numbered, a JPEG at most 1536 pixels on its longer side.
    func markedPhoto(of photo: URL, subjects: PhotoSubjects, into file: URL) async -> Bool
    /// The kept subjects on white as a PNG; returns its short side in pixels. Throws `tooSmall` for a cut-out under
    /// `PhotoInstructionText.minimumShortSide`, and `noSubjects` when none of `keeping` is found.
    func cutOut(_ photo: URL, keeping: Set<Int>, into file: URL) async throws(PhotoPreparationError) -> Int
}

/// Answers from a table keyed by file-name suffix, as `StandInPhotoContent` does, and copies one fixed image as every
/// cut-out; a photo not in the table reads as unreadable. Counts the photos it was asked to find objects in. Writes no
/// pixel of its own.
public struct StandInSubjectFinder: PhotoSubjectFinding {
    private final class Calls: Sendable {
        let finds = Mutex(0)
    }

    public var table: [String: PhotoSubjects]
    public var cutOutImage: URL
    public var shortSide: Int
    private let log = Calls()

    public init(_ subjects: [String: PhotoSubjects], cutOut: URL, shortSide: Int = 1024) {
        self.table = subjects
        self.cutOutImage = cutOut
        self.shortSide = shortSide
    }

    /// How often the objects of a photo were asked for, every photo counted together.
    public var findCalls: Int { log.finds.withLock { $0 } }

    private func lookUp(_ photo: URL) -> PhotoSubjects? {
        let name = photo.lastPathComponent
        if let exact = table[name] { return exact }
        return table.keys.sorted().first { name.hasSuffix($0) }.flatMap { table[$0] }
    }

    public func subjects(in photo: URL) async -> PhotoSubjects? {
        log.finds.withLock { $0 += 1 }
        return lookUp(photo)
    }

    public func markedPhoto(of photo: URL, subjects: PhotoSubjects, into file: URL) async -> Bool {
        guard lookUp(photo) != nil, let data = try? Data(contentsOf: photo) else { return false }
        return (try? data.write(to: file, options: .atomic)) != nil
    }

    public func cutOut(_ photo: URL, keeping: Set<Int>, into file: URL) async throws(PhotoPreparationError) -> Int {
        guard let subjects = lookUp(photo) else { throw .unreadable }
        guard !subjects.kept(from: Array(keeping)).isEmpty else { throw .noSubjects }
        guard shortSide >= PhotoInstructionText.minimumShortSide else { throw .tooSmall(pixels: shortSide) }
        guard let data = try? Data(contentsOf: cutOutImage), (try? data.write(to: file, options: .atomic)) != nil
        else { throw .unreadable }
        return shortSide
    }
}
