import AtelierCore
import AtelierDesigner
import Foundation

/// The eval cases checked into `Evals/cases/`, one `<id>.case.json` per case.
public enum EvalSuite {
    /// Every case in `directory`, sorted by ID.
    ///
    /// Each case must name a fixture room, match its room type, have a minimum soft score in 0…1, list only soft rules
    /// in `expectedRules`, and have its file named after its ID. Its kept items must be valid in the room: a layout of only those items passes validation and
    /// every hard rule.
    public static func load(from directory: URL, fixtures: FixtureCatalog) throws -> [EvalCase] {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
                .filter { $0.hasSuffix(".case.json") }.sorted()
        } catch {
            throw EvalSuiteError.unreadable(file: directory.path, reason: error.localizedDescription)
        }
        var cases: [EvalCase] = []
        for name in names {
            let url = directory.appending(path: name)
            let evalCase: EvalCase
            do {
                evalCase = try ContractCoding.decoder.decode(EvalCase.self, from: Data(contentsOf: url))
            } catch {
                throw EvalSuiteError.unreadable(file: name, reason: String(describing: error))
            }
            try check(evalCase, fileName: name, fixtures: fixtures)
            cases.append(evalCase)
        }
        return cases.sorted { $0.id < $1.id }
    }

    /// The cases whose room is of `type`.
    public static func cases(_ cases: [EvalCase], ofType type: RoomType) -> [EvalCase] {
        cases.filter { $0.roomType == type }
    }

    private static func check(_ evalCase: EvalCase, fileName: String, fixtures: FixtureCatalog) throws {
        let id = evalCase.id
        var problems: [String] = []
        if fileName != "\(id).case.json" { problems.append("the file is named \(fileName), not \(id).case.json") }
        if evalCase.schemaVersion != EvalCase.currentSchemaVersion {
            problems.append("schemaVersion is \(evalCase.schemaVersion), not \(EvalCase.currentSchemaVersion)")
        }
        if !(0...1).contains(evalCase.minimumSoftScore) {
            problems.append("minimumSoftScore is \(evalCase.minimumSoftScore), outside 0 to 1")
        }
        let severities = Dictionary(
            RuleCatalog.standard.rules.map { ($0.id, $0.severity) }, uniquingKeysWith: { first, _ in first })
        for rule in evalCase.expectedRules {
            switch severities[rule] {
            case nil: problems.append("expectedRules names \(rule), which is not a rule")
            case .hard?: problems.append("expectedRules names \(rule), a hard rule; list only soft rules")
            case .soft?: continue
            }
        }
        guard problems.isEmpty else { throw EvalSuiteError.invalidCase(id: id, problems: problems) }

        let room: Room
        do {
            room = try fixtures.room(evalCase.room)
        } catch {
            throw EvalSuiteError.unknownRoom(id: id, room: evalCase.room)
        }
        for required in evalCase.requiredFocalPoints {
            let exists =
                switch required.focalPoint {
                case .item: true
                case .opening(let openingID): room.opening(openingID) != nil
                case .feature(let featureID): room.fixedFeature(featureID) != nil
                case .wallPoint(let wallID, _): room.wall(wallID) != nil
                }
            if !exists { problems.append("requiredFocalPoints names \(required.description), which the room lacks") }
        }
        guard problems.isEmpty else { throw EvalSuiteError.invalidCase(id: id, problems: problems) }
        if room.roomType != evalCase.brief.roomType {
            throw EvalSuiteError.invalidCase(
                id: id,
                problems: [
                    "the brief is for a \(evalCase.brief.roomType.rawValue) but \(evalCase.room) is a "
                        + room.roomType.rawValue
                ])
        }
        try checkKeptItems(of: evalCase, in: room)
    }

    /// A layout of only the kept items (with their zones cleared, since the layout has none) must validate and pass
    /// every hard rule.
    private static func checkKeptItems(of evalCase: EvalCase, in room: Room) throws {
        guard !evalCase.brief.keptItems.isEmpty else { return }
        let layout = evalCase.brief.keptItemsLayout(in: room)
        do {
            _ = try layout.validated(in: room)
        } catch {
            throw EvalSuiteError.invalidKeptItems(id: evalCase.id, problems: error.issues.map(\.description))
        }
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let failures = report.findings.filter { $0.severity == .hard && $0.status == .fail }
        guard failures.isEmpty else {
            throw EvalSuiteError.invalidKeptItems(
                id: evalCase.id, problems: failures.map { "\($0.ruleID): \($0.message)" })
        }
    }
}

public enum EvalSuiteError: Error, Equatable, CustomStringConvertible {
    case unreadable(file: String, reason: String)
    case unknownRoom(id: String, room: String)
    case invalidCase(id: String, problems: [String])
    case invalidKeptItems(id: String, problems: [String])

    public var description: String {
        switch self {
        case .unreadable(let file, let reason):
            "Eval case file \(file) could not be read: \(reason)"
        case .unknownRoom(let id, let room):
            "Eval case \(id) names room '\(room)', which is not a fixture room."
        case .invalidCase(let id, let problems):
            "Eval case \(id) is invalid: " + problems.joined(separator: "; ")
        case .invalidKeptItems(let id, let problems):
            "Eval case \(id) keeps items that are not valid in its room: " + problems.joined(separator: "; ")
        }
    }
}
