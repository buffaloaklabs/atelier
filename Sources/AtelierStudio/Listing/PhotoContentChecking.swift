import Foundation

/// What a product photo shows besides the product, as Apple's Vision framework reads it (decision 544): the
/// characters of text it recognizes and the separate salient objects it finds. A photo with words drawn on it or several
/// pieces in it is a poor one to generate from: a generated model reproduces both.
public struct PhotoContent: Sendable, Equatable {
    /// More recognized characters than this make a photo busy: 8.
    public static let maximumTextCharacters = 8
    /// The smallest share of the frame a salient object counts at: 5%.
    public static let minimumObjectShare = 0.05

    /// The characters of text recognized, spaces left out.
    public var textCharacters: Int
    /// The salient objects at least `minimumObjectShare` of the frame.
    public var salientObjects: Int

    public init(textCharacters: Int, salientObjects: Int) {
        self.textCharacters = textCharacters
        self.salientObjects = salientObjects
    }

    /// Words on it, or at least two pieces in it.
    public var isBusy: Bool { busyReason != nil }

    /// "Shows words" or "Shows several pieces"; `nil` for a photo that is not busy.
    public var busyReason: String? {
        if textCharacters > Self.maximumTextCharacters { return "Shows words" }
        if salientObjects >= 2 { return "Shows several pieces" }
        return nil
    }
}

/// Reads what a downloaded photo shows: `VisionPhotoChecker` in the app, a stand-in in tests.
public protocol PhotoContentChecking: Sendable {
    func content(of file: URL) async -> PhotoContent?
}

/// Answers from a table of file names, for tests and screenshots; a file not in it reads as unknown.
public struct StandInPhotoContent: PhotoContentChecking {
    public var contents: [String: PhotoContent]

    public init(_ contents: [String: PhotoContent]) {
        self.contents = contents
    }

    public func content(of file: URL) async -> PhotoContent? {
        contents[file.lastPathComponent] ?? contents.first { file.lastPathComponent.hasSuffix($0.key) }?.value
    }
}
