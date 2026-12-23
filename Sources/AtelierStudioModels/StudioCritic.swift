#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDevModels
    import AtelierEvals
    import AtelierStudio
    import Foundation
    import Synchronization

    /// One critique as the studio makes it: `CritiqueLoop` with the model looked up by name, every call counted against
    /// the launch's budget and in the ledger, each call's number posted for the run's card, and everything in a
    /// process-group scope of its own, so stopping it ends its CLIs and no other (decision 375).
    public struct StudioCritic: CritiqueCalling {
        private let budget: StudioCallBudget
        private let planImages: (any PlanImageProviding)?

        public init(budget: StudioCallBudget = .shared) {
            self.init(budget: budget, planImages: RenderedPlanImages())
        }

        /// For tests: the plan images (nil attaches none).
        init(budget: StudioCallBudget, planImages: (any PlanImageProviding)?) {
            self.budget = budget
            self.planImages = planImages
        }

        public func critique(
            _ call: CritiqueCall, progress: @escaping @Sendable (CritiqueProgress) -> Void
        ) async -> CritiqueSummary {
            await ProcessGroups.withNewScope {
                let summary = await perform(call, progress: progress)
                await ProcessGroups.terminateAll()
                return summary
            }
        }

        private func perform(
            _ call: CritiqueCall, progress: @escaping @Sendable (CritiqueProgress) -> Void
        ) async -> CritiqueSummary {
            let descriptor: ModelDescriptor
            do {
                descriptor = try budget.descriptor(named: call.modelName)
            } catch {
                return CritiqueSummary(stopped: "There is no model named \(call.modelName): \(error)")
            }
            let atMost = CritiqueCall.mostCalls(candidates: call.candidates.count, rounds: call.rounds)
            let made = Mutex(0)
            let counted = budget.accounting
            let refusal = Mutex<String?>(nil)
            let accounting = CallAccounting { model, billing in
                let number = made.withLock { made in
                    made += 1
                    return made
                }
                progress(.call(number: number, ofAtMost: atMost))
                do {
                    return try await counted.begin(model, billing)
                } catch {
                    refusal.withLock { $0 = String(describing: error) }
                    throw error
                }
            }
            var loop: CritiqueLoop
            do {
                loop = try CritiqueLoop(
                    descriptor: descriptor, attachPlanImages: call.attachPlanImages, planImages: planImages,
                    maximumRounds: call.rounds, accounting: accounting)
            } catch {
                return CritiqueSummary(stopped: "The model \(call.modelName) cannot be made: \(error)")
            }
            loop.keptPieces = call.keptPieces
            loop.appearance = call.appearance
            // The studio's critic may add an item (decision 1217).
            loop.addPlacer = ClosureCriticAddPlacer {
                CriticAddPlacer().place(kind: $0, zoneID: $1, in: $2, room: $3, profile: $4)
            }
            let outcome = await loop.run(
                room: call.room, brief: call.brief,
                candidates: call.candidates.map {
                    CritiqueCandidate(
                        id: $0.variant, layout: $0.layout, profile: $0.profile, appearance: $0.appearance)
                },
                playbook: call.playbook)
            return Self.summary(
                outcome, refusal: outcome.stopReason == .accountingRefused ? refusal.withLock { $0 } : nil)
        }

        /// Why each revision that made no operation was not applied (decision 1217), from its issue at
        /// `/revisions/<i>/<field>`: "Revision 0: the kind is 'bed', and nowhere takes one without failing a hard rule."
        /// Numbered as the refusals are, on one line of at most 200 characters, since an issue may quote the critic.
        static func notApplied(_ issues: [ValidationIssue]) -> [String] {
            issues.compactMap { issue in
                let path = issue.path.split(separator: "/")
                guard path.count >= 2, path[0] == "revisions" else { return nil }
                let field =
                    switch path.last {
                    case "operation": "the operation "
                    case "itemID": "the item "
                    case "kind": "the kind "
                    case "zoneID": "the zone "
                    case "x", "z": "the position "
                    case "yawDegrees": "the turn "
                    default: ""
                    }
                let problem = QuotedName.clean(issue.problem, maximumLength: 200)
                return "Revision \(path[1]): \(field)\(problem)" + (problem.hasSuffix(".") ? "" : ".")
            }
        }

        static func summary(_ outcome: CritiqueOutcome, refusal: String?) -> CritiqueSummary {
            CritiqueSummary(
                rounds: outcome.rounds.map { round in
                    CritiqueSummary.Round(
                        number: round.number,
                        reviews: round.reviews.map { review in
                            CritiqueSummary.Review(
                                candidate: review.candidateID, keep: review.keep, rationale: review.rationale,
                                proposed: review.proposed, applied: review.applied.count,
                                refused: review.refused.map(\.message), plainScoreBefore: review.softScoreBefore,
                                plainScoreAfter: review.softScoreAfter, revisionKept: review.revisionKept,
                                failure: review.failure.map {
                                    DesignFailure(
                                        kind: DesignFailure.Kind(rawValue: $0.kind.rawValue) ?? .transport,
                                        message: $0.message)
                                }, notApplied: notApplied(review.issues))
                        })
                },
                chosen: outcome.chosenID, chosenLayout: outcome.chosen, rationale: outcome.rationale,
                calls: outcome.calls, stopped: outcome.stopped,
                refusal: refusal ?? (outcome.stopReason == .accountingRefused ? outcome.stopped : nil))
        }
    }
#endif
