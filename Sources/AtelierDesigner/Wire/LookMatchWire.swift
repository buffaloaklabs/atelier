import Foundation
import FoundationModels

// The model-facing shape of a look's matches (decision 2114). Products go by labels this app made, and no field is a
// number; the few words on what does not match are only ever shown.

/// The products that suit what was asked for, best first.
@Generable(description: "The listed products that suit what was asked for, best first; none when none does")
struct LookMatchWire: Sendable, Equatable, Codable {
    @Guide(description: "The products that suit the request, best first, each listed product at most once")
    var matches: [LookMatchEntryWire]
}

/// One product that suits it.
@Generable(description: "One product that suits the request")
struct LookMatchEntryWire: Sendable, Equatable, Codable {
    @Guide(description: "The product's label, as listed, such as p3")
    var product: String
    @Guide(
        description: "good: it is what was asked for; close: it is near it, with something that does not match",
        .anyOf(["good", "close"]))
    var quality: String
    @Guide(description: "For close, what does not match, in at most eight words, such as: only in gray. Else empty")
    var misses: String
}
