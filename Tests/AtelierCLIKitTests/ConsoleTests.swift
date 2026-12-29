import Foundation
import Testing

@testable import AtelierCLIKit

/// What the commands' standard streams are given (decision 1980).
struct ConsoleTests {
    @Test func aLineHoldsNothingATerminalWouldObey() {
        let line = "1. Example Sofa\u{1B}[2K\u{1B}[1A · Example Co\n   \t$1,899.00"
        #expect(
            String(decoding: Console.written(line), as: UTF8.self)
                == "1. Example Sofa [2K [1A · Example Co\n   \t$1,899.00\n")
    }
}
