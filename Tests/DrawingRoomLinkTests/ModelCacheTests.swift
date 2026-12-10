import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import DrawingRoomLink

/// The headset's model cache and the Mac's model digests (decision 525).
struct ModelCacheTests {
    /// A clock that moves on a second each time it is read.
    static func steppingClock() -> @Sendable () -> Date {
        let seconds = Mutex(0.0)
        return {
            seconds.withLock { value in
                value += 1
                return Date(timeIntervalSince1970: 1_800_000_000 + value)
            }
        }
    }

    /// A made-up model of `count` bytes filled with `byte`, in a folder of its own, and its digest.
    static func model(_ byte: UInt8, bytes count: Int) throws -> (URL, String) {
        let data = Data(repeating: byte, count: count)
        let file = try temporaryFolder().appending(path: "model.usdz")
        try data.write(to: file)
        return (file, SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    static func cache(_ folder: URL) -> ModelCache {
        ModelCache(folder: folder, capacity: 10_000, clock: steppingClock())
    }

    @Test func aStoredModelIsAHit() async throws {
        let cache = Self.cache(try temporaryFolder())
        let (file, digest) = try Self.model(1, bytes: 1_000)
        let stored = try await cache.store(file, digest: digest, pinned: [])
        #expect(await cache.url(for: digest) == stored)
        #expect(try Data(contentsOf: stored) == Data(repeating: 1, count: 1_000))
        #expect(await cache.totalBytes == 1_000)
        #expect(await cache.url(for: madeUpDigest()) == nil)
    }

    @Test func missingDigestsAreListedInOrderOnce() async throws {
        let cache = Self.cache(try temporaryFolder())
        let (file, digest) = try Self.model(1, bytes: 10)
        _ = try await cache.store(file, digest: digest, pinned: [])
        let b = madeUpDigest("b")
        let c = madeUpDigest("c")
        #expect(await cache.missing([c, digest, b, c, b]) == [c, b])
    }

    @Test func theOldestUnusedIsDroppedFirst() async throws {
        let cache = Self.cache(try temporaryFolder())
        let (a, aDigest) = try Self.model(1, bytes: 4_000)
        let (b, bDigest) = try Self.model(2, bytes: 4_000)
        let (c, cDigest) = try Self.model(3, bytes: 4_000)
        _ = try await cache.store(a, digest: aDigest, pinned: [])
        _ = try await cache.store(b, digest: bDigest, pinned: [])
        #expect(await cache.url(for: aDigest) != nil)
        _ = try await cache.store(c, digest: cDigest, pinned: [])
        #expect(await cache.missing([aDigest, bDigest, cDigest]) == [bDigest])
        #expect(await cache.totalBytes == 8_000)
    }

    @Test func aPinnedModelIsNeverDropped() async throws {
        let cache = Self.cache(try temporaryFolder())
        let (a, aDigest) = try Self.model(1, bytes: 4_000)
        let (b, bDigest) = try Self.model(2, bytes: 4_000)
        let (c, cDigest) = try Self.model(3, bytes: 4_000)
        let (d, dDigest) = try Self.model(4, bytes: 4_000)
        _ = try await cache.store(b, digest: bDigest, pinned: [])
        _ = try await cache.store(a, digest: aDigest, pinned: [])
        _ = try await cache.store(c, digest: cDigest, pinned: [bDigest])
        #expect(await cache.missing([aDigest, bDigest, cDigest]) == [aDigest])
        await #expect(throws: ModelCacheError.full) {
            try await cache.store(d, digest: dDigest, pinned: [bDigest, cDigest])
        }
        #expect(await cache.missing([bDigest, cDigest, dDigest]) == [dDigest])
    }

    @Test func aModelLargerThanTheCacheIsRefused() async throws {
        let cache = Self.cache(try temporaryFolder())
        let (file, digest) = try Self.model(1, bytes: 10_001)
        await #expect(throws: ModelCacheError.tooLarge(bytes: 10_001)) {
            try await cache.store(file, digest: digest, pinned: [])
        }
    }

    @Test func aFileWhoseDigestDiffersIsRefused() async throws {
        let folder = try temporaryFolder()
        let cache = Self.cache(folder)
        let (file, _) = try Self.model(1, bytes: 100)
        await #expect(throws: ModelCacheError.digestMismatch) {
            try await cache.store(file, digest: madeUpDigest(), pinned: [])
        }
        #expect(await cache.totalBytes == 0)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files.filter { $0.hasSuffix(".usdz") }.isEmpty)
    }

    @Test func theIndexSurvivesReopening() async throws {
        let folder = try temporaryFolder()
        let (file, digest) = try Self.model(1, bytes: 1_000)
        let stored = try await Self.cache(folder).store(file, digest: digest, pinned: [])
        let reopened = Self.cache(folder)
        #expect(await reopened.url(for: digest) == stored)
        #expect(await reopened.totalBytes == 1_000)
    }

    @Test func aCorruptIndexStartsEmpty() async throws {
        let folder = try temporaryFolder()
        let (file, digest) = try Self.model(1, bytes: 1_000)
        _ = try await Self.cache(folder).store(file, digest: digest, pinned: [])
        try Data("{not json".utf8).write(to: folder.appending(path: "index.json"))
        let reopened = Self.cache(folder)
        #expect(await reopened.totalBytes == 0)
        #expect(await reopened.url(for: digest) == nil)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files.filter { $0.hasSuffix(".usdz") }.isEmpty)
    }

    @Test func aFileIsHashedOnceUntilItChanges() async throws {
        let calls = Mutex(0)
        let digests = ModelDigests { file in
            calls.withLock { $0 += 1 }
            return try ModelDigests.sha256(of: file)
        }
        let (file, digest) = try Self.model(1, bytes: 500)
        #expect(try await digests.digest(of: file) == (digest, 500))
        _ = try await digests.digest(of: file)
        #expect(calls.withLock { $0 } == 1)
        try Data(repeating: 2, count: 600).write(to: file)
        #expect(try await digests.digest(of: file).byteCount == 600)
        #expect(calls.withLock { $0 } == 2)
    }
}
