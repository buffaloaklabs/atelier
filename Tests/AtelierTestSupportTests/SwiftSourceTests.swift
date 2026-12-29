import AtelierTestSupport
import Testing

struct SwiftSourceTests {
    @Test func everyImportOfAFileIsRead() {
        let text = """
            import Foundation
            @preconcurrency import CFNetwork
            internal import AppKit
            import struct Core.Thing
            #if os(macOS)
                @testable import Indented
            #endif
            // import Commented
            let words = "import Quoted"
            """
        #expect(
            SwiftSource.importedModules(in: text) == ["Foundation", "CFNetwork", "AppKit", "Core", "Indented"])
    }

    @Test func aCallsArgumentsAndBlocksAreRead() throws {
        let source = SwiftSource(
            #"""
            struct Made {
                @Test func binds() async throws {
                    let brace = "} \(call(")")) {"  // }
                    try await Command.$part.withValue({ _ in nil }) {
                        try await Command.Go.parse(["a)", name]).execute(
                            console: console)
                    }
                    let command = try Command.Go.parse([])
                    try await command.execute(console: console)
                    // Command.Go.parse(["commented"])
                }
            }
            """#)
        let calls = source.calls(to: "Command.Go.parse")
        try #require(calls.count == 2)
        #expect(calls[0].arguments == #"["a)", name]"# && calls[0].line == 5)
        #expect(source.chainedMethod(after: calls[0]) == "execute" && source.chainedMethod(after: calls[1]) == nil)
        #expect(source.enclosingHeads(of: calls[0]).last == "try await Command.$part.withValue({ _ in nil })")
        #expect(source.enclosingHeads(of: calls[1]).count == 2)
        #expect(source.functionName(around: calls[0]) == "binds")
        #expect(source.callsOnNames(of: "execute", inTheFunctionAround: calls[1]).map(\.line) == [9])
        #expect(source.calls(to: "Go.parse").isEmpty == false && source.calls(to: "o.parse").isEmpty)
    }
}
