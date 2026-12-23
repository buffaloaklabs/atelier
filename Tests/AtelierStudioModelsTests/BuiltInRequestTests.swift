#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierStudio
    import Foundation
    import Testing

    /// A run of cabinets named as the edit parser's own prompt names it is refused as built in (decision 1368). No model is
    /// called: the answer is made up from the prompt's words.
    struct BuiltInRequestTests {
        /// `dining-cabinets/good`; with `gap`, without `baseCabinet-3`'s number in the row, so its stretch is listed ID by ID.
        @Test(arguments: [false, true])
        func theNameInThePromptComesBackAsARefusal(gap: Bool) async throws {
            let catalog = FixtureCatalog(root: repoRoot.appending(path: "Fixtures"))
            var room = try catalog.room("dining-cabinets")
            let layout = try catalog.layout(room: "dining-cabinets", variant: "good")
            if gap {
                let index = try #require(room.fixedFeatures.firstIndex { $0.id == "baseCabinet-3" })
                room.fixedFeatures[index].id = "baseCabinet-7"
            }
            room = try room.validated()
            let prompt = EditParserPrompt.request(
                EditParserInput(
                    room: room, layout: layout, selectedItemID: nil, profiles: [], housePieces: [], turns: [],
                    words: "Take out the made-up cabinets"))
            // "- baseCabinet-1 to baseCabinet-4, 4 base cabinets in a run along wall-1 that…"
            let line = try #require(
                prompt.components(separatedBy: "\n").first { $0.contains(" base cabinets in a run") })
            let end = try #require(line.range(of: ", 4 base cabinets"))
            let name = String(line[..<end.lowerBound].dropFirst(2))
            #expect(name.contains(gap ? " and " : " to "), "\(name)")

            let reading = EditRequestConversion.read(
                EditRequestWire(edits: [EditWire(type: "remove", itemID: name)]),
                words: "Take out the made-up cabinets",
                layout: layout, room: room, profileTitles: [:], pieceIDs: [])
            #expect(!reading.isFallbackQuestion)
            guard case .edits(let edits, _) = reading.parsed else {
                Issue.record("\(reading)")
                return
            }
            let prepared = try PreparedRoom(room)
            let answer = await EditResolver.resolve(
                edits,
                in: EditResolverContext(
                    room: prepared, layout: layout,
                    report: RuleCatalog.standard.evaluate(prepared: prepared, layout: layout),
                    roomSlug: "dining-cabinets",
                    variant: "good", profile: nil, profiles: [], pieces: [],
                    now: Date(timeIntervalSince1970: 1_800_000_000)
                ))
            guard case .refusal(let words) = answer else {
                Issue.record("\(answer)")
                return
            }
            let ids = room.fixedFeatures.filter { $0.kind == .baseCabinet }.map(\.id)
            #expect(ids.allSatisfy(words.contains) && words.contains("are built in"), "\(words)")
        }
    }
#endif
