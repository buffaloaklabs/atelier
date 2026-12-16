import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("ProgramMessage")
struct ProgramMessageTests {
    func parse(_ text: String, id: Int? = 7) throws -> ProgramMessage {
        try ProgramMessage.parse(Data(text.utf8), requestID: id)
    }

    @Test func everyMessageTypeReads() throws {
        #expect(
            try parse(
                #"{"type":"hello","protocol":1,"formatVersion":1,"id":"p","version":"1","capabilities":["read"]}"#)
                == .hello(protocol: 1, formatVersion: 1, id: "p", version: "1", capabilities: ["read"]))
        #expect(
            try parse(#"{"type":"fetch","id":"a","method":"GET","url":"https://x.example.com/"}"#)
                == .fetch(id: "a", method: "GET", url: "https://x.example.com/", headers: [:], body: nil))
        #expect(try parse(#"{"type":"delete","id":7,"itemID":"A"}"#) == .delete(itemID: "A"))
        #expect(try parse(#"{"type":"state","cursor":"page-2"}"#) == .state(cursor: "page-2"))
        #expect(try parse(#"{"type":"progress","done":3,"estimatedTotal":9}"#) == .progress(done: 3, estimatedTotal: 9))
        #expect(try parse(#"{"type":"problem","message":"x"}"#) == .problem("x"))
        #expect(
            try parse(#"{"type":"error","kind":"auth","message":"no","fatal":true}"#)
                == .error(kind: .auth, message: "no", fatal: true))
        #expect(
            try parse(#"{"type":"done","count":3,"complete":true,"fetches":2}"#)
                == .done(count: 3, complete: true, fetches: 2))
        #expect(try parse(#"{"type":"check","ok":false,"message":"bad key"}"#) == .check(ok: false, message: "bad key"))
    }

    @Test func aProductKeepsItsFieldsAndLosesItsID() throws {
        guard case .product(let line) = try parse(#"{"type":"product","id":7,"itemID":"A","name":"N"}"#) else {
            Issue.record("not a product")
            return
        }
        let object = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
        #expect(object["id"] == nil && object["itemID"] as? String == "A" && object["type"] as? String == "product")
    }

    @Test func aBooleanIsNotANumberAndANumberIsNotABoolean() {
        #expect(throws: ProgramProtocolError.self) {
            try parse(#"{"type":"done","count":true,"complete":true,"fetches":0}"#)
        }
        #expect(throws: ProgramProtocolError.self) {
            try parse(#"{"type":"done","count":1,"complete":1,"fetches":0}"#)
        }
        #expect(throws: ProgramProtocolError.self) {
            try parse(#"{"type":"done","count":1.5,"complete":true,"fetches":0}"#)
        }
    }

    @Test func badLinesAreRefusedWithoutTheirContent() {
        let secretish = "supersecretvalue"  // a value that sits in a bad line, never in the error
        for text in [
            "not json", "[1]", #"{"no":"type"}"#, #"{"type":"problem"}"#,
            #"{"type":"problem","message":"\#(secretish)","id":"x"}"#,
            #"{"type":"problem","id":8,"message":"x"}"#, #"{"type":"problem","id":"7","message":"x"}"#,
            #"{"type":"state","cursor":"\#(String(repeating: "x", count: 5000))"}"#,
            #"{"type":"error","kind":"weird","message":"m"}"#, #"{"type":"delete","itemID":""}"#,
            #"{"type":"fetch","id":"","method":"GET","url":"u"}"#,
            #"{"type":"fetch","id":"a","method":"GET","url":"u","headers":{"a":1}}"#,
            #"{"type":"header","formatVersion":2}"#, #"{"type":"header","terms":{"mayStoreProducts":"yes"}}"#,
        ] {
            do {
                _ = try parse(text)
                Issue.record("accepted \(text.prefix(40))")
            } catch {
                #expect(!"\(error)".contains(secretish))
            }
        }
        #expect(throws: ProgramProtocolError.self) {
            try ProgramMessage.parse(Data(repeating: 0x20, count: ProgramProtocol.maximumLine + 1), requestID: 1)
        }
    }

    @Test func anUnknownTypeNamesAtMostAShortPrintableForm() {
        do {
            _ = try parse(#"{"type":"\#(String(repeating: "é", count: 100))abc"}"#)
        } catch {
            #expect("\(error)".count < 120 && "\(error)".allSatisfy { $0.isASCII })
        }
    }

    @Test func theHostsLinesAreCompactSortedJSONEndingInALineFeed() throws {
        let hello = String(decoding: HostMessage.hello.encoded(), as: UTF8.self)
        #expect(hello == "{\"formatVersions\":[1],\"host\":\"drawing-room/1\",\"protocols\":[1],\"type\":\"hello\"}\n")
        let read = String(
            decoding: HostMessage.read(
                id: 1, settings: ["k": .secret(isSet: true), "s": .text("v")], limit: nil, offline: true
            ).encoded(), as: UTF8.self)
        #expect(
            read
                == "{\"id\":1,\"limit\":null,\"offline\":true,\"settings\":{\"k\":{\"secret\":true,\"set\":true},\"s\":\"v\"},\"state\":null,\"type\":\"read\"}\n"
        )
        #expect(String(decoding: HostMessage.shutdown.encoded(), as: UTF8.self) == "{\"type\":\"shutdown\"}\n")
    }

    @Test func aBinaryBodyTravelsAsBase64AndTextAsText() throws {
        let binary = Data([0xFF, 0xFE, 0x00, 0x41])
        let line = String(
            decoding: HostMessage.response(id: "a", status: 200, headers: [:], body: binary).encoded(), as: UTF8.self)
        #expect(line.contains("\"bodyBase64\":\"//4AQQ==\"") && !line.contains("\"body\":"))
        let text = String(
            decoding: HostMessage.response(id: "a", status: 404, headers: ["X": "y"], body: Data("héllo".utf8))
                .encoded(),
            as: UTF8.self)
        #expect(text.contains("\"body\":\"héllo\"") && text.contains("\"status\":404"))
    }

    @Test func responseHeadersAreBounded() throws {
        let headers = Dictionary(
            uniqueKeysWithValues: (0..<100).map { ("h\($0)", String(repeating: "v", count: 5000)) })
        let line = HostMessage.response(id: "a", status: 200, headers: headers, body: Data()).encoded()
        let object = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
        let sent = try #require(object["headers"] as? [String: String])
        #expect(sent.count == ProgramProtocol.maximumResponseHeaders)
        #expect(sent.values.allSatisfy { $0.count == ProgramProtocol.maximumHeaderValue })
    }
}

@Suite("ProgramSandboxProfile")
struct ProgramSandboxProfileTests {
    let install = "/opt/plugins/example-program"
    let home = "/" + "Users/someone"
    let scratch = "/var/folders/ab/run-1/scratch"

    @Test func theProfileDeniesByDefaultAndTheNetworkAndWritesOnlyScratch() throws {
        let profile = try ProgramSandboxProfile.make(
            installFolder: install, scratchFolder: scratch, interpreterPrefix: nil)
        #expect(profile.hasPrefix("(version 1)\n(deny default)\n(import \"system.sb\")\n"))
        #expect(profile.contains("(deny network*)"))
        let writes = profile.split(separator: "\n").filter { $0.contains("file-write*") }
        #expect(writes.count == 1 && writes[0].contains("(subpath \"\(scratch)\")") && !writes[0].contains(install))
        let exec = try #require(profile.split(separator: "\n").first { $0.contains("process-exec*") })
        #expect(exec.contains("(subpath \"\(install)\")") && exec.contains("\"/usr/bin\"") && !exec.contains(scratch))
        #expect(!profile.contains("network-outbound") && !profile.contains("(allow default)"))
    }

    @Test func anInterpreterIsGrantedItsHomebrewKegAndNothingBroader() throws {
        let path = "/opt/homebrew/Cellar/python@3.12/3.12.1/bin/python3.12"
        let prefix = try #require(ProgramSandboxProfile.interpreterPrefix(for: path))
        #expect(prefix == "/opt/homebrew/Cellar/python@3.12/3.12.1")
        let profile = try ProgramSandboxProfile.make(
            installFolder: install, scratchFolder: scratch, interpreterPrefix: prefix)
        #expect(profile.contains("(subpath \"\(prefix)\")"))
        #expect(ProgramSandboxProfile.interpreterPrefix(for: "/bin/sh") == nil)
        #expect(ProgramSandboxProfile.interpreterPrefix(for: "/usr/bin/ruby") == nil)
        #expect(
            ProgramSandboxProfile.interpreterPrefix(for: "/usr/local/Cellar/node/22.1.0/bin/node")
                == "/usr/local/Cellar/node/22.1.0")
        // Never a home folder, and never a parent of a keg.
        for refused in ["\(home)/bin/python3", "\(home)/tool", "\(home)/.cargo/bin/deno", "/opt/tool"] {
            #expect(ProgramSandboxProfile.interpreterPrefix(for: refused) == nil, "\(refused)")
            #expect(!ProgramSandboxProfile.isAllowedRealInterpreter(refused), "\(refused)")
            #expect(!ProgramSandboxProfile.isAllowedInterpreterName(refused), "\(refused)")
        }
        #expect(ProgramSandboxProfile.interpreterPrefix(for: "/opt/homebrew/Cellar/python@3.12") == nil)
        #expect(ProgramSandboxProfile.interpreterPrefix(for: "/opt/homebrew/Cellar/python@3.12/3.12.1") == nil)
        #expect(
            ProgramSandboxProfile.isAllowedRealInterpreter("/bin/sh")
                && ProgramSandboxProfile.isAllowedRealInterpreter(path))
        #expect(!ProgramSandboxProfile.isAllowedRealInterpreter("/opt/homebrew/bin/python3"), "a link, not a real path")
        #expect(ProgramSandboxProfile.isAllowedInterpreterName("/opt/homebrew/bin/python3"))
        #expect(ProgramSandboxProfile.isAllowedInterpreterName("/opt/homebrew/opt/python@3.12/bin/python3.12"))
        #expect(!ProgramSandboxProfile.isAllowedInterpreterName("\(home)/bin/python3"))
        let summary = ProgramSandboxProfile.readableSummary(interpreterPrefix: prefix).joined(separator: "; ")
        #expect(summary.contains(prefix) && summary.contains("/usr/lib") && !summary.contains("/usr/local"))
    }

    @Test func ancestorsMayBeLookedAtNotListedAndUsrLocalIsNeverRead() throws {
        let profile = try ProgramSandboxProfile.make(
            installFolder: "\(home)/Library/plugins/example-program", scratchFolder: scratch, interpreterPrefix: nil)
        let lines = profile.split(separator: "\n").map(String.init)
        let metadata = try #require(lines.first { $0.hasPrefix("(allow file-read-metadata") })
        #expect(metadata.contains("(literal \"\(home)/Library\")") && metadata.contains("(literal \"/" + "Users\")"))
        for line in lines where line.hasPrefix("(allow file-read*") || line.hasPrefix("(allow file-read-data") {
            #expect(!line.contains("(literal \"\(home)"), "\(line)")
            #expect(!line.contains("(literal \"/var"), "\(line)")
        }
        #expect(!profile.contains("(subpath \"/usr\")") && !profile.contains("/usr/local"))
        #expect(profile.contains("(subpath \"/usr/lib\")"))
    }

    @Test func pathsAreEscapedAndBadOnesRefused() throws {
        let profile = try ProgramSandboxProfile.make(
            installFolder: "/tmp/a \"b\"/c\\d", scratchFolder: scratch, interpreterPrefix: nil)
        #expect(profile.contains("/tmp/a \\\"b\\\"/c\\\\d"))
        #expect(throws: ProgramSandboxProfile.ProfileError.self) {
            try ProgramSandboxProfile.make(installFolder: "relative", scratchFolder: scratch, interpreterPrefix: nil)
        }
        #expect(throws: ProgramSandboxProfile.ProfileError.self) {
            try ProgramSandboxProfile.make(installFolder: "/tmp/a\nb", scratchFolder: scratch, interpreterPrefix: nil)
        }
    }

    @Test func theEnvironmentHasNoHomeAndNothingInherited() {
        let environment = ProgramSandboxProfile.environment(scratchFolder: scratch)
        #expect(Set(environment.keys) == ["PATH", "LANG", "TMPDIR", "DRAWING_ROOM_PLUGIN"])
        #expect(environment["PATH"] == "/usr/bin:/bin" && environment["TMPDIR"] == scratch)
    }
}
