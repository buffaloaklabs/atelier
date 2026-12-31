import AtelierCore
import Foundation
import Synchronization

/// What a designer run asks for: one call per style, in order.
public struct DesignRequest: Sendable, Equatable {
    /// The room's slug.
    public var roomSlug: String
    public var briefText: String
    /// One call per entry, in this order; `nil` is no style.
    public var profileIDs: [String?]
    public var modelName: String
    public var path: DesignPath
    /// The active layout's locked items the owner keeps: placed by the user, and locked.
    public var keptItems: [PlacedItem]
    /// The active layout's items that stand in the room's closets, locked or not: every result keeps each at its pose,
    /// with its own `locked` (decision 1325). A model is told only their names (decision 1317).
    public var closetItems: [PlacedItem]
    /// Whether the plan's image goes to a model that can see it.
    public var attachPlanImage: Bool
    /// Whether to ask the model to propose window coverings.
    public var includeCoverings: Bool
    /// By kept item ID, its piece's style in words, which every call's prompt lists (decision 1065).
    public var keptPieces: [String: KeptPieceStyle]
    /// The room's appearance in words, which every call's prompt carries; `nil` leaves it out (decision 1271) unless
    /// `suggestFinishes` is on (decision 1268).
    public var appearance: AppearanceNotes?
    /// Whether to ask the model to propose wall and floor finishes.
    public var suggestFinishes: Bool

    public init(
        roomSlug: String, briefText: String, profileIDs: [String?], modelName: String, path: DesignPath = .intent,
        keptItems: [PlacedItem] = [], closetItems: [PlacedItem] = [], attachPlanImage: Bool = true,
        includeCoverings: Bool = false, keptPieces: [String: KeptPieceStyle] = [:],
        appearance: AppearanceNotes? = nil, suggestFinishes: Bool = false
    ) {
        self.appearance = appearance
        self.suggestFinishes = suggestFinishes
        self.closetItems = closetItems
        self.keptPieces = keptPieces
        self.roomSlug = roomSlug
        self.briefText = briefText
        self.profileIDs = profileIDs
        self.modelName = modelName
        self.path = path
        self.keptItems = keptItems
        self.attachPlanImage = attachPlanImage
        self.includeCoverings = includeCoverings
    }
}

/// A designer run's progress. Every attempt event carries `attempt`, the index in the request's `profileIDs`, since two
/// attempts may share a style.
public enum DesignJobEvent: Sendable, Equatable {
    case queued(attempt: Int, profileID: String?)
    case calling(attempt: Int, since: Date)
    case solving(attempt: Int)
    case repairing(attempt: Int)
    case saved(attempt: Int, variant: String, isValid: Bool, softScore: Double)
    case failed(attempt: Int, DesignFailure)
    case refused(attempt: Int, String)
    case canceled(attempt: Int)
    /// The run's record could not be written; the layouts were saved all the same.
    case recordNotSaved(String)
    case finished(recordID: String)
}

/// One designer run (decision 373): a call per style through a `DesignCalling`, each result rescored, repaired when it
/// fails a hard rule, and saved as a new layout of the room, with the run recorded in the house's `designer/`.
public enum DesignJob {
    /// What a valid or repaired result still gets before it is saved, moving nothing: real products for what it proposes
    /// for the windows (decision 2137). This job reads neither.
    public typealias Dress = @Sendable (_ layout: Layout, _ room: Room) async -> Layout

    /// Test hooks; the app passes none.
    struct Hooks: Sendable {
        /// Awaited by the single consumer before it would repair attempt `attempt`'s result.
        var beforeRepair: (@Sendable (_ attempt: Int) async -> Void)?
    }

    /// Runs `request` in `room` (prepared from the store's room) and saves each result into `store`.
    ///
    /// Each style's brief is the text with the room's type, `profileID` the style and `keptItems` the request's, its
    /// closet items after them (decision 1325).
    /// Calls start in the request's order, up to `designer.concurrency(forModel:)` at once. A refusal ends the run's
    /// calls: those not yet made are `refused` with its words, those in flight finish. A `limit` failure does the same
    /// for the model. Each result is rescored under its profile; an invalid one is repaired (decision 373); then saved
    /// with `store.addVariant(named:layout:)` under `DesignVariantName.make`, taking the next suffix on
    /// `variantExists`. Rescoring and repair run on one detached task, one result at a time. The record is saved after
    /// every attempt ends.
    ///
    /// Canceling the task cancels the calls in flight and the solves and starts no other call; every result whose call
    /// had already returned is still rescored and saved, without a repair that had not started (decision 373); each
    /// attempt with no result is reported `canceled`.
    public static func run(
        _ request: DesignRequest, room: PreparedRoom, store: ProjectStore, library: DesignRunLibrary,
        designer: any DesignCalling, playbook: Playbook?, profiles: [String: DesignProfile],
        now: @escaping @Sendable () -> Date = Date.init, timeZone: TimeZone = .current,
        dress: Dress? = nil,
        progress: @escaping @Sendable (DesignJobEvent) -> Void
    ) async -> DesignRunRecord {
        await run(
            request, room: room, store: store, library: library, designer: designer, playbook: playbook,
            profiles: profiles, now: now, timeZone: timeZone, hooks: Hooks(), dress: dress,
            progress: progress)
    }

    static func run(
        _ request: DesignRequest, room: PreparedRoom, store: ProjectStore, library: DesignRunLibrary,
        designer: any DesignCalling, playbook: Playbook?, profiles: [String: DesignProfile],
        now: @escaping @Sendable () -> Date, timeZone: TimeZone, hooks: Hooks,
        dress: Dress? = nil,
        progress: @escaping @Sendable (DesignJobEvent) -> Void
    ) async -> DesignRunRecord {
        let startedAt = now()
        let brief = DesignBrief(
            text: request.briefText, roomType: room.room.roomType, requiredZones: [], requiredKinds: [],
            keptItems: request.keptItems + request.closetItems)
        let record = DesignRunRecord(
            id: library.newID(kind: .design, at: startedAt), kind: .design, room: request.roomSlug, brief: brief,
            model: request.modelName, path: request.path, profileIDs: request.profileIDs, startedAt: startedAt)
        let count = request.profileIDs.count
        for (index, profileID) in request.profileIDs.enumerated() {
            progress(.queued(attempt: index, profileID: profileID))
        }

        let (messages, inbox) = AsyncStream.makeStream(of: Message.self)
        let stopped = StopFlag()
        let consumer = Task.detached(priority: .userInitiated) {
            var saver = Saver(
                record: record, request: request, room: room, store: store, library: library, profiles: profiles,
                stopped: stopped, startedAt: startedAt, timeZone: timeZone, hooks: hooks,
                dress: dress, progress: progress)
            saver.write()
            for await message in messages {
                await saver.handle(message)
            }
            saver.record.endedAt = now()
            saver.write()
            return saver.record
        }

        let concurrency = max(1, designer.concurrency(forModel: request.modelName))
        await withTaskCancellationHandler {
            await withTaskGroup(of: (Int, DesignCallResult).self) { group in
                var next = 0
                var inFlight = 0
                // Why no further call is made: a refusal's words, or the model's usage limit.
                var halt: String?
                func launch() {
                    while inFlight < concurrency, next < count, halt == nil, !Task.isCancelled,
                        !stopped.isSet
                    {
                        let index = next
                        next += 1
                        inFlight += 1
                        var styled = brief
                        styled.profileID = request.profileIDs[index]
                        let call = DesignCall(
                            room: room.room, brief: styled, modelName: request.modelName, path: request.path,
                            attachPlanImage: request.attachPlanImage, playbook: playbook,
                            includeCoverings: request.includeCoverings, keptPieces: request.keptPieces,
                            appearance: request.appearance, suggestFinishes: request.suggestFinishes)
                        group.addTask {
                            // The card's elapsed time is the wall clock's; `now` names the layouts, and `--now`
                            // fixes it for screenshots.
                            progress(.calling(attempt: index, since: Date()))
                            let result = await designer.design(call) { stage in
                                if stage == .solving { progress(.solving(attempt: index)) }
                            }
                            return (index, result)
                        }
                    }
                }
                launch()
                while let finished = await group.next() {
                    let (index, result) = finished
                    inFlight -= 1
                    if let refusal = result.refusal {
                        halt = halt ?? refusal
                    } else if result.failure?.kind == .limit {
                        halt =
                            halt
                            ?? "\(ModelNameText.readable(request.modelName)) reached its usage limit, so no further "
                            + "call was made: "
                            + (result.failure?.message ?? "")
                    }
                    inbox.yield(.result(index, result))
                    launch()
                }
                // The attempts never called.
                for index in next..<count {
                    inbox.yield(halt.map { .notCalled(index, refusal: $0) } ?? .notCalled(index, refusal: nil))
                }
            }
        } onCancel: {
            stopped.set()
        }
        inbox.finish()
        let finished = await consumer.value
        progress(.finished(recordID: finished.id))
        return finished
    }

    enum Message: Sendable {
        case result(Int, DesignCallResult)
        /// Never called: refused with these words, or canceled when `nil`.
        case notCalled(Int, refusal: String?)
    }

    /// Whether the run was stopped, set once by the cancellation handler.
    final class StopFlag: Sendable {
        private let value = Mutex(false)
        var isSet: Bool { value.withLock { $0 } }
        func set() { value.withLock { $0 = true } }
    }

    /// The run's single consumer: rescoring, repair, naming, saving and the record, one attempt at a time.
    private struct Saver {
        var record: DesignRunRecord
        let request: DesignRequest
        let room: PreparedRoom
        let store: ProjectStore
        let library: DesignRunLibrary
        let profiles: [String: DesignProfile]
        let stopped: StopFlag
        let startedAt: Date
        let timeZone: TimeZone
        let hooks: Hooks
        let dress: Dress?
        let progress: @Sendable (DesignJobEvent) -> Void
        /// The names this run has saved, so two of its attempts never share one.
        var used: Set<String> = []
        var recordProblemReported = false

        mutating func handle(_ message: Message) async {
            switch message {
            case .notCalled(let index, let refusal?):
                end(Attempt(attempt: index, profileID: profileID(index), ending: .refused, refusal: refusal))
                progress(.refused(attempt: index, refusal))
            case .notCalled(let index, nil):
                end(Attempt(attempt: index, profileID: profileID(index), ending: .canceled))
                progress(.canceled(attempt: index))
            case .result(let index, let result):
                await handle(index, result)
            }
        }

        private mutating func handle(_ index: Int, _ result: DesignCallResult) async {
            var attempt = Attempt(attempt: index, profileID: profileID(index), ending: .failed, call: result.record)
            if let refusal = result.refusal {
                attempt.ending = .refused
                attempt.refusal = refusal
                end(attempt)
                progress(.refused(attempt: index, refusal))
                return
            }
            guard let made = result.layout else {
                let failure = result.failure ?? DesignFailure(kind: .answer, message: "The call gave no layout.")
                attempt.failure = failure
                if failure.kind == .canceled {
                    attempt.ending = .canceled
                    end(attempt)
                    progress(.canceled(attempt: index))
                } else {
                    end(attempt)
                    progress(.failed(attempt: index, failure))
                }
                return
            }
            attempt.made = made
            let profile = profileID(index).flatMap { profiles[$0] }
            // Locked until it is saved, so repair leaves the closets' items where they stand.
            var layout = ClosetRegions.keeping(request.closetItems, in: made, locked: true)
            var report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
            if !report.isValid {
                await hooks.beforeRepair?(index)
                if stopped.isSet {
                    // No repair starts after a stop: the result is saved as made, and shows as invalid.
                    attempt.unrepairedAfterStop = true
                } else {
                    progress(.repairing(attempt: index))
                    var options = RepairOptions(
                        batchSize: 2, snapsRugs: profile?.allowsRugsOffDirections != true,
                        extraYaws: profile?.allowsAngledFurniture == true)
                    options.heldItemIDs = Set(request.closetItems.filter { !$0.locked }.map(\.id))
                    let repaired = LayoutRepairer.repair(layout, in: room, options: options, profile: profile)
                    attempt.repair = RepairSummaryText(repaired)
                    if let fixed = repaired.layout {
                        layout = fixed
                        report = repaired.report
                    }
                }
            }
            // Each as the active layout has it, its own `locked` included (decision 1325).
            var kept = ClosetRegions.keeping(request.closetItems, in: layout, locked: false)
            if let dress { kept = await dress(kept, room.room) }
            switch save(kept, profileID: profileID(index)) {
            case .success(let variant):
                attempt.variant = variant
                attempt.ending = report.isValid ? .saved : .savedInvalid
                end(attempt)
                progress(.saved(attempt: index, variant: variant, isValid: report.isValid, softScore: report.softScore))
            case .failure(let error):
                let failure = DesignFailure(
                    kind: .setup, message: "The layout could not be saved: \(error.description)")
                attempt.failure = failure
                end(attempt)
                progress(.failed(attempt: index, failure))
            }
        }

        /// Saves `layout` under a new name, taking the next suffix while a name is taken.
        private mutating func save(_ layout: Layout, profileID: String?) -> Result<String, ProjectStoreError> {
            var taken = used
            do {
                taken.formUnion(try store.manifest().variants.map(\.name))
            } catch {
                return .failure(error)
            }
            while true {
                let name = DesignVariantName.make(profileID: profileID, at: startedAt, timeZone: timeZone, taken: taken)
                do {
                    try store.addVariant(named: name, layout: layout)
                    used.insert(name)
                    return .success(name)
                } catch .variantExists {
                    taken.insert(name)
                } catch {
                    return .failure(error)
                }
            }
        }

        private func profileID(_ index: Int) -> String? {
            request.profileIDs[index]
        }

        /// Records the attempt's end, in request order, and writes the record.
        private mutating func end(_ attempt: Attempt) {
            record.attempts.removeAll { $0.attempt == attempt.attempt }
            record.attempts.append(attempt)
            record.attempts.sort { $0.attempt < $1.attempt }
            write()
        }

        /// Writes the record whole; a failure is reported once, since the layouts are saved all the same.
        mutating func write() {
            do throws(DesignRunLibraryError) {
                try library.save(record)
            } catch {
                guard !recordProblemReported else { return }
                recordProblemReported = true
                progress(.recordNotSaved(error.description))
            }
        }
    }

    typealias Attempt = DesignRunRecord.Attempt
}
