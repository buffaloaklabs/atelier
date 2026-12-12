import Foundation

/// How a write into a project package or a house is coordinated with other readers and writers of the file, such as
/// iCloud Drive's sync (decision 753). `ProjectStore` and `House` run each write inside `coordinateWriting`, which
/// calls `body` with the URL to write, once access is granted; a refusal is thrown. Core defines the seam and its
/// pass-through, `UncoordinatedFiles`; the studio sets `SystemFileCoordinator`, an `NSFileCoordinator`.
public protocol FileCoordinating: Sendable {
    func coordinateWriting(at url: URL, _ body: (URL) throws -> Void) throws
}

/// No coordination: `body` runs at once. Every store's default, so a test or a command never needs a coordinator.
public struct UncoordinatedFiles: FileCoordinating {
    public init() {}

    public func coordinateWriting(at url: URL, _ body: (URL) throws -> Void) throws {
        try body(url)
    }
}
