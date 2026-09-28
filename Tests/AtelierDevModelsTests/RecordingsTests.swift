#if os(macOS)
    import Foundation
    import Testing

    struct RecordingsTests {
        /// The repo may become public: a recording keeps only what the parsers read.
        @Test func recordingsContainNoAccountOrMachineData() throws {
            let forbidden = [
                "utilization", "resetsAt", "cost", "slash_commands", "skills", "plugins", "claude_code_version",
                "apiKeySource", "timestamp", "/Users/", "@",
            ]
            let names = ["claude-code-structured", "codex-structured"]
            for name in names {
                let text = String(decoding: try recording(name), as: UTF8.self)
                for word in forbidden {
                    #expect(!text.contains(word), "\(name) contains \(word)")
                }
            }
            let directory = try #require(Bundle.module.url(forResource: "Recorded", withExtension: nil))
            let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            #expect(Set(files) == Set(names.map { "\($0).jsonl" }))
        }
    }
#endif
