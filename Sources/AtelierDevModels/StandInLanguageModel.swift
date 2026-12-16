#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import Foundation
    import FoundationModels

    /// The model named `stand-in`: it answers the suggestion index's style judge and kind proposer from the request
    /// alone, with no network, no process and no call to any real model (decision 934).
    ///
    /// Its answers are made up. Each is a pure function of the product's name and the style's ID (a SHA-256 of
    /// them), valid in the wire formats of `StyleJudgmentWire` and `KindProposalWire`, so a run with it is the same
    /// every time and exercises the index end to end for free. The kind is read from words in the product's name and
    /// category, never judged. A judgment it makes is recorded under the model name `stand-in`, which no real model
    /// has, so it is never mistaken for a real one. Any other request gets an empty answer, which fails validation.
    public struct StandInLanguageModel: LanguageModel, Hashable {
        /// The name the registry gives it, and the name a judgment records.
        public static let name = "stand-in"  // `SuggestionJudgmentLine.standInModel`, which a test keeps equal

        public init() {}

        public var capabilities: LanguageModelCapabilities {
            LanguageModelCapabilities([.vision, .guidedGeneration])
        }

        public var executorConfiguration: StandInLanguageModel { self }

        public struct Executor: LanguageModelExecutor {
            public init(configuration: StandInLanguageModel) throws {}

            public func respond(
                to request: LanguageModelExecutorGenerationRequest,
                model: StandInLanguageModel,
                streamingInto channel: LanguageModelExecutorGenerationChannel
            ) async throws {
                var instructions = ""
                var prompt = ""
                for entry in request.transcript {
                    switch entry {
                    case .instructions(let value): instructions += Self.text(of: value.segments) + "\n"
                    case .prompt(let value): prompt = Self.text(of: value.segments)
                    default: continue
                    }
                }
                let answer = StandInAnswers.answer(instructions: instructions, prompt: prompt)
                await channel.send(.response(action: .appendText(answer, tokenCount: 0)))
            }

            private static func text(of segments: [Transcript.Segment]) -> String {
                segments.compactMap { segment in
                    switch segment {
                    case .text(let text): text.content
                    case .structure(let structure): structure.content.jsonString
                    default: nil
                    }
                }
                .joined(separator: "\n")
            }
        }
    }

    /// The stand-in's answers as plain functions of the request's text.
    enum StandInAnswers {
        /// Words in a name or category, in order, to the kind they suggest; the first match wins.
        static let kindWords: [(String, FurnitureKind)] = [
            ("sectional", .sectional), ("loveseat", .loveseat), ("sofa", .sofa), ("couch", .sofa),
            ("armchair", .armchair), ("lounge chair", .armchair), ("accent chair", .armchair),
            ("dining chair", .diningChair), ("desk chair", .deskChair), ("office chair", .deskChair),
            ("coffee table", .coffeeTable), ("side table", .sideTable), ("end table", .sideTable),
            ("console table", .consoleTable), ("dining table", .diningTable), ("nightstand", .nightstand),
            ("floor lamp", .floorLamp), ("table lamp", .tableLamp), ("wall lamp", .wallLamp),
            ("sconce", .wallLamp), ("pendant", .ceilingLight), ("chandelier", .ceilingLight), ("rug", .rug),
            ("bookcase", .bookshelf), ("bookshelf", .bookshelf), ("shelving", .shelvingUnit),
            ("tv stand", .tvStand), ("sideboard", .sideboard), ("dresser", .dresser), ("desk", .desk),
            ("ottoman", .ottoman), ("pouf", .ottoman), ("bench", .bench), ("bed", .bed), ("mirror", .mirror),
        ]

        static func answer(instructions: String, prompt: String) -> String {
            if instructions.contains("You name what one product") { return kindAnswer(prompt: prompt) }
            if instructions.contains("You judge one furniture product") { return judgmentAnswer(prompt: prompt) }
            return "{}"
        }

        /// The value after `label` on the first line of `prompt` that starts with it.
        static func field(_ label: String, in prompt: String) -> String {
            prompt.split(separator: "\n", omittingEmptySubsequences: false)
                .first { $0.hasPrefix(label) }.map { String($0.dropFirst(label.count)) } ?? ""
        }

        static func kind(of text: String) -> String {
            let lower = text.lowercased()
            return kindWords.first { lower.contains($0.0) }?.1.rawValue ?? StyleJudgment.notFurnitureWord
        }

        static func kindAnswer(prompt: String) -> String {
            let words = field("Name: ", in: prompt) + " " + field("Category: ", in: prompt)
            return "{\"kind\": \"\(kind(of: words))\"}"
        }

        /// A number from 0 to 99 that depends only on `text`.
        static func bucket(_ text: String) -> Int {
            let digest = SHA256Digest.hex(of: Data(text.utf8))
            return Int(digest.prefix(8), radix: 16).map { $0 % 100 } ?? 0
        }

        static func judgmentAnswer(prompt: String) -> String {
            let name = field("Name: ", in: prompt)
            var ids: [String] = []
            var inStyles = false
            for line in prompt.split(separator: "\n", omittingEmptySubsequences: false) {
                if line == "Styles:" {
                    inStyles = true
                } else if inStyles, line.hasPrefix("- "), let colon = line.firstIndex(of: ":") {
                    ids.append(String(line[line.index(line.startIndex, offsetBy: 2)..<colon]))
                } else if inStyles, line.isEmpty {
                    break
                }
            }
            // At most two typical, a few compatible, the rest off: the shape version 2's instructions ask for.
            let verdicts = ids.map { id -> String in
                let value = bucket("\(name)|\(id)")
                let word = value < 3 ? "typical" : value < 35 ? "compatible" : "off"
                return "{\"profileID\": \"\(id)\", \"verdict\": \"\(word)\"}"
            }
            let weights = VisualWeight.allCases.map(\.rawValue)
            let legs = Legs.allCases.map(\.rawValue)
            let ornaments = Ornament.allCases.map(\.rawValue)
            let materials = StyleJudgment.generalMaterials
            let pick = bucket(name)
            return """
                {"verdicts": [\(verdicts.joined(separator: ", "))], "kind": "\(kind(of: name))", \
                "materials": ["\(materials[pick % materials.count])"], \
                "visualWeight": "\(weights[pick % weights.count])", "legs": "\(legs[pick % legs.count])", \
                "ornament": "\(ornaments[pick % ornaments.count])"}
                """
        }
    }
#endif
