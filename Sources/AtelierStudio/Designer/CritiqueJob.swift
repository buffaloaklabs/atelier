import AtelierCore
import Foundation

/// A critique run's progress.
public enum CritiqueJobEvent: Sendable, Equatable {
    case progress(CritiqueProgress)
    case saved(variant: String, isValid: Bool, softScore: Double)
    /// Nothing was chosen, or the choice could not be saved: why.
    case choseNothing(String)
    case canceled
    /// The run's record could not be written.
    case recordNotSaved(String)
    case finished(recordID: String)
}

/// One critique run (decision 375): two to six valid layouts of the room reviewed by a critic, its choice saved as a new
/// layout, and the run recorded in the house's `designer/`.
public enum CritiqueJob {
    /// The fewest and the most candidates.
    public static let candidateRange = 2...6

    /// Why `candidates` cannot be critiqued, checked before any call: fewer than two or more than six, or one that fails
    /// a hard rule under its profile; `nil` when they can.
    public static func refusal(_ candidates: [CritiqueCandidateInput], in room: PreparedRoom) -> String? {
        guard candidateRange.contains(candidates.count) else {
            return "A critique takes two to six layouts; \(candidates.count) were chosen."
        }
        for candidate in candidates {
            let report = RuleCatalog.standard.evaluate(
                prepared: room, layout: candidate.layout, mode: .firstHardFailure, profile: candidate.profile)
            if !report.isValid {
                return "\(candidate.variant) fails a hard rule. Repair it first."
            }
        }
        return nil
    }

    /// Refuses fewer than two or more than six candidates, or an invalid one, before any call. Runs the critic; saves
    /// the chosen layout as a new variant (`DesignVariantName.critique`) when there is one, rescored under its
    /// profile; records the run with `kind` `.critique`. A layout is never overwritten.
    public static func run(
        _ call: CritiqueCall, roomSlug: String, store: ProjectStore, library: DesignRunLibrary,
        critic: any CritiqueCalling, now: @escaping @Sendable () -> Date = Date.init, timeZone: TimeZone = .current,
        progress: @escaping @Sendable (CritiqueJobEvent) -> Void
    ) async -> DesignRunRecord {
        let startedAt = now()
        var record = DesignRunRecord(
            id: library.newID(kind: .critique, at: startedAt), kind: .critique, room: roomSlug, brief: call.brief,
            model: call.modelName, path: nil, profileIDs: call.candidates.map { $0.profile?.id },
            startedAt: startedAt)
        record.candidates = call.candidates.map(\.variant)
        func finish(_ record: inout DesignRunRecord) {
            record.endedAt = now()
            do throws(DesignRunLibraryError) {
                try library.save(record)
            } catch {
                progress(.recordNotSaved(error.description))
            }
            progress(.finished(recordID: record.id))
        }
        if let refusal = refusal(call.candidates, in: call.room) {
            record.critique = CritiqueSummary(stopped: refusal)
            progress(.choseNothing(refusal))
            finish(&record)
            return record
        }
        let summary = await critic.critique(call) { progress(.progress($0)) }
        record.critique = summary
        guard let chosen = summary.chosen, let layout = summary.chosenLayout else {
            if Task.isCancelled {
                progress(.canceled)
            } else {
                progress(.choseNothing(summary.refusal ?? summary.stopped ?? "The critic chose nothing."))
            }
            finish(&record)
            return record
        }
        let profile = call.candidates.first { $0.variant == chosen }?.profile
        let report = RuleCatalog.standard.evaluate(prepared: call.room, layout: layout, profile: profile)
        var taken: Set<String>
        do {
            taken = Set(try store.manifest().variants.map(\.name))
        } catch {
            progress(.choseNothing("The choice could not be saved: \(error.description)"))
            finish(&record)
            return record
        }
        while true {
            let name = DesignVariantName.critique(chosen: chosen, at: startedAt, timeZone: timeZone, taken: taken)
            do {
                try store.addVariant(named: name, layout: layout)
                record.savedVariant = name
                progress(.saved(variant: name, isValid: report.isValid, softScore: report.softScore))
                break
            } catch .variantExists {
                taken.insert(name)
            } catch {
                progress(.choseNothing("The choice could not be saved: \(error.description)"))
                break
            }
        }
        finish(&record)
        return record
    }
}
