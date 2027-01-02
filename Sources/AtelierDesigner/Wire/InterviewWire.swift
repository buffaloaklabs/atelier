import Foundation
import FoundationModels

// The model-facing shape of an interview's step (decision 2154). Styles, furniture and layouts go by labels and words
// this app listed, and no field is a number.

/// The next question, or the summary that ends the interview.
@Generable(description: "The next interview question, or the summary that ends the interview")
struct InterviewStepWire: Sendable, Equatable, Codable {
    @Guide(description: "ask: one more question; finish: the summary", .anyOf(["ask", "finish"]))
    var action: String
    @Guide(description: "For ask, the question in one or two short sentences. Else empty")
    var question: String
    @Guide(
        description: "For ask, how it is answered. For finish, open",
        .anyOf(["open", "chooseOne", "chooseSeveral", "looks", "layouts"]))
    var form: String
    @Guide(description: "For chooseOne and chooseSeveral, two to six short answers to pick from. Else empty")
    var options: [String]
    @Guide(description: "For looks, the labels of two or three styles to compare, such as s3. Else empty")
    var styles: [String]
    @Guide(description: "For looks, one of the listed kinds of furniture. Else empty")
    var furniture: String
    @Guide(description: "For layouts, the label of one listed pair, such as l1. Else empty")
    var layouts: String
    @Guide(description: "For finish, the brief, from what the person said alone. Else empty")
    var brief: String
    @Guide(description: "For finish, lasting facts the person stated about the room's people and uses. Else empty")
    var lasting: String
    @Guide(description: "For finish, the labels of up to three styles that suit the answers, best first. Else empty")
    var suitedStyles: [String]
}
