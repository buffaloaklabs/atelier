#if os(macOS)
    import AtelierStudio
    import Darwin
    import Foundation
    import Testing

    @testable import AtelierPluginHost

    /// The parts of the live host that start no process: line splitting, the event queue, the quarantine clearing and the
    /// folder measuring. Nothing here starts a program.
    @Suite("HostParts")
    struct HostPartsTests {
        @Test func linesSplitAcrossChunksAndStayInOrder() {
            var buffer = LineBuffer(maximumLine: 20)
            #expect(buffer.append(Data("ab".utf8)).isEmpty)
            #expect(buffer.append(Data("c\nde".utf8)) == [.line(Data("abc".utf8))])
            #expect(buffer.append(Data("f\n\ng".utf8)) == [.line(Data("def".utf8)), .line(Data())])
            #expect(buffer.append(Data("\n".utf8)) == [.line(Data("g".utf8))])
        }

        @Test func aLineOverTheLimitIsReportedOnceAndItsRestDiscarded() {
            var buffer = LineBuffer(maximumLine: 5)
            #expect(buffer.append(Data("123456789".utf8)) == [.tooLong])
            #expect(buffer.append(Data("more more".utf8)).isEmpty)
            #expect(buffer.append(Data("end\nok\n".utf8)) == [.line(Data("ok".utf8))])
            // Exactly at the limit is fine; one over, across a chunk, is not.
            #expect(buffer.append(Data("12345\n".utf8)) == [.line(Data("12345".utf8))])
            #expect(buffer.append(Data("123".utf8)).isEmpty)
            #expect(buffer.append(Data("456\nz\n".utf8)) == [.tooLong, .line(Data("z".utf8))])
        }

        @Test func theQueueHandsOutEventsInOrderAndTimesOutSilent() async {
            let queue = EventQueue()
            queue.push(.line(Data("a".utf8)))
            queue.push(.closed)
            #expect(await queue.next(within: 1) == .line(Data("a".utf8)))
            #expect(await queue.next(within: 1) == .closed)
            #expect(await queue.next(within: 0.05) == .silent)
            async let waiting = queue.next(within: 5)
            try? await Task.sleep(for: .milliseconds(50))
            queue.push(.lineTooLong)
            #expect(await waiting == .lineTooLong)
        }

        @Test func theFileLimitIsSixtyFourMebibytesInTheShellsBlocks() {
            #expect(SandboxedProgramHost.fileBlocks(PluginCeilings.programFileBytes) == 65_536)
            #expect(SandboxedProgramHost.fileBlocks(1) == 1)
        }

        @Test func aFullQueuePushesBackAndLosesNothing() async {
            let queue = EventQueue(maxLines: 16, maxBytes: 1024 * 1024)
            let producer = Thread {
                for index in 0..<5_000 {
                    let data = Data("\(index)".utf8)
                    while !queue.hasRoom(for: data.count) { Thread.sleep(forTimeInterval: 0.001) }
                    queue.push(.line(data))
                }
            }
            producer.start()
            var received: [String] = []
            while received.count < 5_000 {
                guard case .line(let data) = await queue.next(within: 10) else { break }
                received.append(String(decoding: data, as: UTF8.self))
                if received.count % 500 == 0 { try? await Task.sleep(for: .milliseconds(5)) }
            }
            #expect(received == (0..<5_000).map(String.init))
        }

        @Test func aCanceledWaitReturnsAtOnce() async {
            let queue = EventQueue()
            let task = Task { await queue.next(within: 30) }
            try? await Task.sleep(for: .milliseconds(50))
            task.cancel()
            let started = ContinuousClock.now
            #expect(await task.value == .silent)
            #expect(ContinuousClock.now - started < .seconds(5))
        }

        @Test func quarantineIsClearedFromReadOnlyFilesAndTheirModesStay() throws {
            let folder = FileManager.default.temporaryDirectory.appending(
                path: "quarantine-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(
                at: folder.appending(path: "bin"), withIntermediateDirectories: true)
            defer {
                _ = chmod(folder.appending(path: "bin").path, 0o755)
                try? FileManager.default.removeItem(at: folder)
            }
            let file = folder.appending(path: "bin/plugin")
            try Data("x".utf8).write(to: file)
            let value = "0083;5f5e1000;Safari;"
            #expect(setxattr(file.path, QuarantineClearing.attribute, value, value.utf8.count, 0, 0) == 0)
            #expect(setxattr(folder.path, QuarantineClearing.attribute, value, value.utf8.count, 0, 0) == 0)
            #expect(chmod(file.path, 0o444) == 0 && chmod(folder.appending(path: "bin").path, 0o555) == 0)
            try QuarantineClearing.clear(in: folder)
            #expect(getxattr(file.path, QuarantineClearing.attribute, nil, 0, 0, 0) == -1 && errno == ENOATTR)
            #expect(getxattr(folder.path, QuarantineClearing.attribute, nil, 0, 0, 0) == -1 && errno == ENOATTR)
            let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
            #expect(mode == 0o444)
            // A folder with nothing marked is not an error.
            try QuarantineClearing.clear(in: folder)
        }

        @Test func aFoldersBytesAreItsFilesAndAGroupWithNoMembersIsZero() throws {
            let folder = FileManager.default.temporaryDirectory.appending(
                path: "measure-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder.appending(path: "a"), withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            try Data(count: 1000).write(to: folder.appending(path: "a/one"))
            try Data(count: 24).write(to: folder.appending(path: "two"))
            #expect(RunningProgram.bytes(in: folder.path) == 1024)
            let measured = RunningProgram.measure(folder: folder.path)
            #expect(
                measured.entries == 3 && !measured.exceeds(bytes: 2000, entries: 10)
                    && measured.exceeds(bytes: 100, entries: 10))
            #expect(measured.exceeds(bytes: 5000, entries: 2))
            #expect(RunningProgram.residentBytes(ofGroup: getpgrp()) > 0, "this test process is in its own group")
            #expect(RunningProgram.residentBytes(ofGroup: 99_999_999) == 0)
        }
    }
#endif
