import Foundation
import Testing

@testable import AtelierCore

/// The issues every tagged union's schema reports for a spread of bad values, one line each.
private func unionMessageLines() -> [String] {
    let definitions = ContractSchemas.definitions
    var lines: [String] = []
    for name in ["FocalPoint", "Relationship", "AlternativeScope", "EditOperation"] {
        guard let schema = definitions[name], case .oneOf(let alternatives) = schema else {
            lines.append("\(name): not a oneOf")
            continue
        }
        let tags = alternatives.compactMap { alternative -> String? in
            guard case .object(let properties, _, _, _) = alternative, case .const(let tag) = properties["type"] else {
                return nil
            }
            return tag
        }
        var inputs = [#"{}"#, #"{"type": "bogus"}"#, #""text""#, #"{"id": "x"}"#, #"{"type": 3}"#]
        inputs += tags.map { #"{"type": "\#($0)"}"# }
        if let first = tags.first { inputs.append(#"{"type": "\#(first)", "extra": 1}"#) }
        for input in inputs {
            let issues = JSONSchemaValidator.validate(Data(input.utf8), against: schema, definitions: definitions)
            lines.append("\(name) \(input) -> " + issues.map { "\($0.path): \($0.problem)" }.joined(separator: " | "))
        }
    }
    return lines
}

/// How the validator reports a `oneOf` that nothing matches.
struct SchemaUnionMessageTests {
    private func styleIssues(_ json: String) -> [ValidationIssue] {
        JSONSchemaValidator.validate(
            Data(json.utf8), against: DoorSwing.jsonSchema, definitions: ContractSchemas.definitions)
    }

    /// An unknown door style is named against all four styles, whichever of the hinge fields are present.
    @Test(arguments: [
        #"{"style": "revolving"}"#,
        #"{"style": "revolving", "hinge": "nearStart"}"#,
        #"{"style": "revolving", "hinge": "nearStart", "direction": "inward"}"#,
    ])
    func unknownDoorStyleNamesEveryStyle(_ json: String) {
        #expect(
            styleIssues(json) == [
                ValidationIssue(
                    path: "/style", problem: "is 'revolving', which is not one of: hinged, sliding, pocket, bifold")
            ])
    }

    /// A known style still gets its own alternative's issues.
    @Test func knownDoorStyleIsReportedAgainstItsOwnAlternative() {
        #expect(styleIssues(#"{"style": "hinged"}"#).map(\.path) == ["/direction", "/hinge"])
        #expect(styleIssues(#"{"style": "pocket", "hinge": "sideways"}"#).map(\.path) == ["/hinge"])
    }

    /// Every tagged union reports exactly as it did before `DoorSwing` became a `oneOf` (recorded from `main` at
    /// `d60d743`), with the four relations M2 added (`inRoom`, `inCorner`, `facesFocalPoint`, `seatedAt`) reported the
    /// same way. `setProfile` (decision 285) has no required field, so an `EditOperation` with no `type` now reports
    /// only the missing `type`. `setPiece` (decision 306) is reported as every other case, and `setSurfaces`
    /// (decision 763), whose `surfaces` is optional, as `setProfile` is, and so is `setCoverings` (decision 883).
    /// `ignoreFinding` and `restoreFinding` (decision 1404) each require their one field.
    /// `setZonePurpose` (decision 1201) is reported as every other case, and `stand` (decision 1830) requires only its
    /// item, as `setSeatHeight` (decision 1872) does.
    @Test func taggedUnionsReportAsBefore() {
        #expect(unionMessageLines() == Self.recordedOnMain)
    }

    static let recordedOnMain = [
        #"FocalPoint {} -> /id: is required but missing | /type: is required but missing"#,
        #"FocalPoint {"type": "bogus"} -> /type: must be one of: item, opening, feature, wallPoint"#,
        #"FocalPoint "text" -> : must be an object, not a string"#,
        #"FocalPoint {"id": "x"} -> /type: is required but missing"#,
        #"FocalPoint {"type": 3} -> /type: must be one of: item, opening, feature, wallPoint"#,
        #"FocalPoint {"type": "item"} -> /id: is required but missing"#,
        #"FocalPoint {"type": "opening"} -> /id: is required but missing"#,
        #"FocalPoint {"type": "feature"} -> /id: is required but missing"#,
        #"FocalPoint {"type": "wallPoint"} -> /offset: is required but missing | /wallID: is required but missing"#,
        #"FocalPoint {"type": "item", "extra": 1} -> /id: is required but missing | /extra: is not an allowed field"#,
        #"Relationship {} -> /item: is required but missing | /type: is required but missing"#,
        #"Relationship {"type": "bogus"} -> /type: must be one of: faces, againstWall, centeredOn, inFrontOf, beside, flanking, onRug, near, awayFrom, around, inRoom, inCorner, facesFocalPoint, seatedAt"#,
        #"Relationship "text" -> : must be an object, not a string"#,
        #"Relationship {"id": "x"} -> /item: is required but missing | /type: is required but missing | /id: is not an allowed field"#,
        #"Relationship {"type": 3} -> /type: must be one of: faces, againstWall, centeredOn, inFrontOf, beside, flanking, onRug, near, awayFrom, around, inRoom, inCorner, facesFocalPoint, seatedAt"#,
        #"Relationship {"type": "faces"} -> /item: is required but missing | /target: is required but missing"#,
        #"Relationship {"type": "againstWall"} -> /item: is required but missing"#,
        #"Relationship {"type": "centeredOn"} -> /item: is required but missing | /target: is required but missing"#,
        #"Relationship {"type": "inFrontOf"} -> /item: is required but missing | /target: is required but missing"#,
        #"Relationship {"type": "beside"} -> /item: is required but missing | /side: is required but missing | /target: is required but missing"#,
        #"Relationship {"type": "flanking"} -> /items: is required but missing | /target: is required but missing"#,
        #"Relationship {"type": "onRug"} -> /items: is required but missing | /legs: is required but missing | /rug: is required but missing"#,
        #"Relationship {"type": "near"} -> /item: is required but missing | /maxDistance: is required but missing | /target: is required but missing"#,
        #"Relationship {"type": "awayFrom"} -> /item: is required but missing | /minDistance: is required but missing | /target: is required but missing"#,
        #"Relationship {"type": "around"} -> /items: is required but missing | /target: is required but missing"#,
        #"Relationship {"type": "inRoom"} -> /item: is required but missing"#,
        #"Relationship {"type": "inCorner"} -> /item: is required but missing"#,
        #"Relationship {"type": "facesFocalPoint"} -> /item: is required but missing"#,
        #"Relationship {"type": "seatedAt"} -> /desk: is required but missing | /item: is required but missing"#,
        #"Relationship {"type": "faces", "extra": 1} -> /item: is required but missing | /target: is required but missing | /extra: is not an allowed field"#,
        #"AlternativeScope {} -> /type: is required but missing"#,
        #"AlternativeScope {"type": "bogus"} -> /type: must be one of: item, zone, room"#,
        #"AlternativeScope "text" -> : must be an object, not a string"#,
        #"AlternativeScope {"id": "x"} -> /type: is required but missing"#,
        #"AlternativeScope {"type": 3} -> /type: must be one of: item, zone, room"#,
        #"AlternativeScope {"type": "item"} -> /id: is required but missing"#,
        #"AlternativeScope {"type": "zone"} -> /id: is required but missing"#,
        #"AlternativeScope {"type": "room"} -> "#,
        #"AlternativeScope {"type": "item", "extra": 1} -> /id: is required but missing | /extra: is not an allowed field"#,
        #"EditOperation {} -> /type: is required but missing"#,
        #"EditOperation {"type": "bogus"} -> /type: must be one of: move, rotate, swap, add, remove, restyle, changeZoneIntent, lock, unlock, tryAlternative, resize, place, setProfile, setPiece, setSurfaces, setCoverings, ignoreFinding, restoreFinding, setZonePurpose, stand, setSeatHeight"#,
        #"EditOperation "text" -> : must be an object, not a string"#,
        #"EditOperation {"id": "x"} -> /type: is required but missing | /id: is not an allowed field"#,
        #"EditOperation {"type": 3} -> /type: must be one of: move, rotate, swap, add, remove, restyle, changeZoneIntent, lock, unlock, tryAlternative, resize, place, setProfile, setPiece, setSurfaces, setCoverings, ignoreFinding, restoreFinding, setZonePurpose, stand, setSeatHeight"#,
        #"EditOperation {"type": "move"} -> /itemID: is required but missing | /position: is required but missing"#,
        #"EditOperation {"type": "rotate"} -> /itemID: is required but missing | /yawDegrees: is required but missing"#,
        #"EditOperation {"type": "swap"} -> /constraint: is required but missing | /itemID: is required but missing"#,
        #"EditOperation {"type": "add"} -> /item: is required but missing"#,
        #"EditOperation {"type": "remove"} -> /itemID: is required but missing"#,
        #"EditOperation {"type": "restyle"} -> /instruction: is required but missing"#,
        #"EditOperation {"type": "changeZoneIntent"} -> /purpose: is required but missing | /zoneID: is required but missing"#,
        #"EditOperation {"type": "lock"} -> /itemID: is required but missing"#,
        #"EditOperation {"type": "unlock"} -> /itemID: is required but missing"#,
        #"EditOperation {"type": "tryAlternative"} -> /scope: is required but missing"#,
        #"EditOperation {"type": "resize"} -> /itemID: is required but missing | /size: is required but missing"#,
        #"EditOperation {"type": "place"} -> /item: is required but missing"#,
        #"EditOperation {"type": "setProfile"} -> "#,
        #"EditOperation {"type": "setPiece"} -> /itemID: is required but missing"#,
        #"EditOperation {"type": "setSurfaces"} -> "#,
        #"EditOperation {"type": "setCoverings"} -> "#,
        #"EditOperation {"type": "ignoreFinding"} -> /ignore: is required but missing"#,
        #"EditOperation {"type": "restoreFinding"} -> /finding: is required but missing"#,
        #"EditOperation {"type": "setZonePurpose"} -> /purpose: is required but missing | /zoneID: is required but missing"#,
        #"EditOperation {"type": "stand"} -> /itemID: is required but missing"#,
        #"EditOperation {"type": "setSeatHeight"} -> /itemID: is required but missing"#,
        #"EditOperation {"type": "move", "extra": 1} -> /itemID: is required but missing | /position: is required but missing | /extra: is not an allowed field"#,
    ]
}
