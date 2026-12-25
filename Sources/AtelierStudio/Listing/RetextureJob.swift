import AtelierCore
import Foundation

/// A paid retexture offered to the owner (decision 568): its price against the month's cap, what it asks for, and a
/// retexture of the same piece with the same prompt paid for earlier and not yet downloaded, which is downloaded
/// rather than paid for again, or, when it cannot be (its answer lost, or its model downloaded and unusable), shown
/// with why and discarded before a new one is paid for (decision 600).
public struct RetextureOffer: Sendable, Equatable {
    public var estimate: Money
    public var monthToDate: Money
    public var cap: Money
    public var prompt: RetexturePrompt
    public var quality: GenerationOptions.TextureQuality
    public var earlier: PendingGeneration?

    public init(
        estimate: Money, monthToDate: Money, cap: Money, prompt: RetexturePrompt,
        quality: GenerationOptions.TextureQuality = .standard, earlier: PendingGeneration? = nil
    ) {
        self.estimate = estimate
        self.monthToDate = monthToDate
        self.cap = cap
        self.prompt = prompt
        self.quality = quality
        self.earlier = earlier
    }
}

/// A retextured model, downloaded and prepared like any model (working and full levels), in the job's work folder; the
/// catalog's original is untouched.
public struct RetexturedModel: Sendable, Equatable {
    public var working: URL
    public var full: URL?
    /// The turn that brings the model's front to +z: the original's, since the service keeps the frame it was sent.
    public var frontTurnDegrees: Double
    public var record: RetextureRecord
    /// The pending record, which stays in the catalog until the owner keeps or gives up the result, since the work
    /// folder holds the only copy (decision 1610): `ProductCatalogStoring.forgetPending(_:)` then removes it.
    public var pending: PendingGeneration

    public init(
        working: URL, full: URL?, frontTurnDegrees: Double, record: RetextureRecord, pending: PendingGeneration
    ) {
        self.working = working
        self.full = full
        self.frontTurnDegrees = frontTurnDegrees
        self.record = record
        self.pending = pending
    }
}

/// Retexture with Tripo… (decision 568): a catalog entry's original model retextured by a paid service, paid as a
/// generation is (decisions 441, 443 and 453): the price and the month's spend shown first, the price reserved, a
/// pending record written before the task is created and replaced by the task's, a refusal releasing the reservation,
/// a lost answer kept as charged, and an interrupted task downloaded later without paying again.
public actor RetextureJob {
    public let entry: CatalogEntry
    public let prompt: RetexturePrompt
    private let services: ListingServices
    private let workFolder: URL
    private let now: @Sendable () -> Date

    public init(
        entry: CatalogEntry, prompt: RetexturePrompt, services: ListingServices, workFolder: URL,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.entry = entry
        self.prompt = prompt
        self.services = services
        self.workFolder = workFolder
        self.now = now
    }

    /// The price, the month's spend and cap, and any retexture of this entry with this prompt still pending.
    public func offer(quality: GenerationOptions.TextureQuality = .standard) async throws(ListingFailure)
        -> RetextureOffer
    {
        guard let retexturer = services.retexturer, let spending = services.spending else {
            throw .generation(.noKey(.missing(.tripo)))
        }
        guard services.catalog.modelURL(for: entry) != nil else {
            throw .modelUnusable("The piece's catalog entry has no model to retexture.")
        }
        let spent: Money
        let cap: Money
        do {
            spent = try await spending.monthToDate()
            cap = try await spending.cap()
        } catch {
            throw .catalog(error.description)
        }
        let same = ((try? services.catalog.pendingRetextures(of: entry.id, now: now())) ?? []).filter {
            $0.prompt == prompt.text
        }
        let earlier = same.first(where: \.canRetry) ?? same.first
        return RetextureOffer(
            estimate: retexturer.estimate(quality), monthToDate: spent, cap: cap, prompt: prompt, quality: quality,
            earlier: earlier)
    }

    /// The retexture the owner confirmed in `offer`: the earlier one downloaded when there is one, else a new one
    /// paid for. Canceled after submission, the record and the reservation stay and `.canceledAfterCharge` is thrown.
    public func run(_ offer: RetextureOffer, progress: @escaping @Sendable (GenerationProgress) -> Void = { _ in })
        async throws(ListingFailure) -> RetexturedModel
    {
        guard let retexturer = services.retexturer, let spending = services.spending else {
            throw .generation(.noKey(.missing(.tripo)))
        }
        if let earlier = offer.earlier {
            guard earlier.canRetry else { throw .modelUnusable(Self.unfinishableReason(earlier)) }
            return try await finish(earlier, retexturer: retexturer, progress: progress)
        }
        guard let original = services.catalog.modelURL(for: entry) else {
            throw .modelUnusable("The piece's catalog entry has no model to retexture.")
        }
        let request = RetextureRequest(model: original, prompt: offer.prompt, quality: offer.quality)
        // A model that cannot be sent is refused before any money is reserved (decision 605).
        do throws(GenerationError) {
            try await retexturer.checkUpload(original)
        } catch {
            throw .modelUnusable(error.description)
        }
        let pending: PendingGeneration
        do {
            pending = try await RecordedSubmission.submit(
                service: retexturer.service, imageName: offer.prompt.image?.lastPathComponent ?? "",
                estimate: offer.estimate,
                product: RecordedSubmission.Product(
                    identifiers: entry.identifiers.compactMap(ProductIdentifier.init(key:)), name: entry.name,
                    maker: entry.maker, productURL: entry.productURL),
                retexture: RecordedSubmission.Retexture(entryID: entry.id, prompt: offer.prompt.text),
                spending: spending, catalog: services.catalog, now: now()
            ) { () async throws(GenerationError) -> SubmittedGeneration in
                try await retexturer.submit(request)
            }.pending
        } catch {
            switch error {
            case .capReached(let sentence): throw .capReached(sentence)
            case .spending(let reason): throw .catalog(reason)
            case .notRecorded: throw .catalog(error.description)
            case .refused(.canceled): throw .canceled
            case .refused(let refusal): throw .generation(refusal)
            case .outcomeUnknown(let unknown, _): throw .generation(unknown)
            }
        }
        return try await finish(pending, retexturer: retexturer, progress: progress)
    }

    /// Gives up an earlier retexture the owner discards, as `ListingJob.discardPending` does a generation: its
    /// reservation, unless already settled with the task's cost, is settled at the estimate, since the service may
    /// have charged it, and its record is removed (decision 600). A record no longer in the catalog was settled when it
    /// was removed, and is refused: `false` (decision 1613).
    @discardableResult
    public func discard(_ pending: PendingGeneration) async -> Bool {
        guard let stored = services.catalog.storedPending(taskID: pending.taskID) else { return false }
        if !stored.isCostSettled, let id = stored.ledgerReservationID, let spending = services.spending {
            await spending.settle(
                SpendingReservation(id: id, service: stored.service, estimate: stored.estimate),
                cost: stored.estimate)
        }
        try? services.catalog.removePending(taskID: stored.taskID)
        return true
    }

    /// Why an earlier retexture cannot be downloaded.
    public static func unfinishableReason(_ pending: PendingGeneration) -> String {
        if !pending.isConfirmed {
            return "Tripo's answer to an earlier retexture with these words was lost, so it cannot be found; it was "
                + "counted as charged (\(pending.estimate.words))."
        }
        return "An earlier retexture with these words was charged "
            + "(\((pending.chargedCost ?? pending.estimate).words)) and downloaded, but its model could not be used."
    }

    /// Waits for a submitted retexture, settles its cost by the record's reservation, once, and prepares its model. The
    /// record stays, its cost on it, until the owner keeps or gives up the result (decision 1610). Canceled at any
    /// point, `.canceledAfterCharge`, and the next try downloads it again.
    private func finish(
        _ given: PendingGeneration, retexturer: any ModelRetexturing,
        progress: @escaping @Sendable (GenerationProgress) -> Void
    ) async throws(ListingFailure) -> RetexturedModel {
        var pending = services.catalog.storedPending(taskID: given.taskID) ?? given
        let reservation = pending.ledgerReservationID.map {
            SpendingReservation(id: $0, service: pending.service, estimate: pending.estimate)
        }
        let model: GeneratedModel
        do {
            model = try await retexturer.waitForRetexture(
                SubmittedGeneration(taskID: pending.taskID, submittedAt: pending.submittedAt),
                into: workFolder.appending(path: "retexture-\(pending.taskID)"), progress: progress)
        } catch {
            switch error {
            case .canceled: throw .canceledAfterCharge
            case .ended:
                if !pending.isCostSettled, let reservation, let spending = services.spending {
                    await spending.settle(reservation, cost: Money(amount: 0, currency: "USD"))
                }
                try? services.catalog.removePending(taskID: pending.taskID)
            case .expired:
                if !pending.isCostSettled, let reservation, let spending = services.spending {
                    await spending.settle(reservation, cost: pending.estimate)
                }
                try? services.catalog.removePending(taskID: pending.taskID)
            default: break
            }
            throw .generation(error)
        }
        if !pending.isCostSettled {
            if let reservation, let spending = services.spending {
                await spending.settle(reservation, cost: model.cost)
            }
            pending.chargedCost = model.cost
            try? services.catalog.addPending(pending)
        }
        if Task.isCancelled { throw .canceledAfterCharge }
        let prepared: PreparedModelFile
        do {
            prepared = try await services.preparer.prepare(
                file: model.file, workFolder: workFolder.appending(path: "retexture-levels-\(pending.taskID)"))
        } catch {
            // Canceled, the failure says nothing about the model.
            if Task.isCancelled { throw .canceledAfterCharge }
            // Paid and downloaded but unusable: the record stays, marked settled, so trying again charges nothing more.
            pending.settled = true
            try? services.catalog.addPending(pending)
            throw .modelUnusable(error.description)
        }
        if Task.isCancelled { throw .canceledAfterCharge }
        let record = RetextureRecord(
            service: retexturer.service, requestID: pending.taskID,
            cost: pending.chargedCost ?? model.cost, at: now(),
            prompt: pending.prompt ?? prompt.text, imageURL: prompt.imageSource,
            imageRole: prompt.imageRole.map { $0 == .view ? .view : .style })
        return RetexturedModel(
            working: prepared.working, full: prepared.full,
            frontTurnDegrees: Angle.normalized(entry.frontTurnDegrees + model.frontTurnDegrees), record: record,
            pending: pending)
    }
}
