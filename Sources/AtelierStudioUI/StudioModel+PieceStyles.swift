#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// The pieces' styles in the studio (decisions 1060 to 1069): the room's style from the active layout's placed
    /// pieces, the owner's choice in the piece sheet, Judge Style, and judging a piece once when it is added, only
    /// after the owner has chosen the judge's model.
    extension StudioModel {
        // MARK: The room's style from its pieces

        /// The profiles a piece's style is read against: the playbook's with the personal profile, in the style
        /// choices' order. A personal profile of learned targets alone is a style choice but not one of these, since it
        /// says nothing about a piece's style (decision 1240).
        var pieceStyleProfiles: [DesignProfile] { styleChoices.filter { !$0.isLearnedOnly } }

        /// The active layout's placed pieces' blend; `nil` with no layout open.
        var piecesStyle: PieceStyleBlend? {
            guard let layout = session?.layout else { return nil }
            // Keyed by the profiles too, so a playbook or personal profile read again measures again (decision 1076).
            let profiles = Dictionary(
                pieceStyleProfiles.map { ($0.id, $0.version) }, uniquingKeysWith: { first, _ in first })
            if let cached = piecesStyleCache, cached.layout == layout, cached.pieces == pieces,
                cached.profiles == profiles
            {
                return cached.blend
            }
            let blend = PieceStyleBlend.measure(layout, pieces: pieces, profiles: pieceStyleProfiles)
            piecesStyleCache = (layout, pieces, profiles, blend)
            return blend
        }

        /// The profile the placed pieces are closest to; `nil` when none is marked.
        var closestStyleID: String? { piecesStyle?.closest?.profileID }
        /// The runner-up, when close behind.
        var runnerUpStyleID: String? { piecesStyle?.runnerUp?.profileID }

        /// Each style's title inside a sentence about the pieces, by ID: the personal profile's is "your taste"
        /// (decision 1399).
        var styleTitles: [String: String] {
            Dictionary(
                pieceStyleProfiles.map { ($0.id, PieceStyleText.title(of: $0, starts: false)) },
                uniquingKeysWith: { first, _ in first })
        }

        /// "Closest to your pieces: Mid-Century Modern, then Retro · from 3 of 4 placed pieces"; `nil` when nothing is
        /// marked.
        var piecesStyleLine: String? {
            piecesStyle.flatMap { PieceStyleText.closestLine($0, titles: styleTitles) }
        }

        /// The gallery's line when nothing is marked.
        var piecesStyleEmptyReason: String? {
            piecesStyle.flatMap(PieceStyleText.emptyReason)
        }

        /// By kept item ID, its piece's style in words, for the designer's and critic's prompts (decision 1065).
        func keptPieceNotes(for items: [PlacedItem]) -> [String: KeptPieceStyle] {
            KeptPieceStyle.notes(for: items, pieces: pieces, profiles: pieceStyleProfiles)
        }

        // MARK: The owner's choice

        /// Sets the owner's choice for piece `id`: `typical` and `compatible` profile IDs, either may be empty, so the
        /// owner can say a piece is compatible only or typical of nothing (decision 1074). Only
        /// `clearPieceStyleChoice(of:)` removes a choice. A catalog edit with no undo.
        func setPieceStyleChoice(typical: [String], compatible: [String], of id: String) {
            guard !isMovingHouse else {
                pieceStyleNotes[id] = StudioModel.houseMoving
                return
            }
            let choice = PieceStyle.Choice(
                typical: typical, compatible: compatible.filter { !typical.contains($0) }, date: Date())
            do {
                try pieceCatalog.setStyleChoice(choice, of: id)
                pieceStyleNotes[id] = nil
                recordStyleChoice(choice, of: id)
            } catch {
                pieceStyleNotes[id] = error.description
            }
            reloadPieces(readingPlacements: false)
        }

        /// Marks `profileID` typical, compatible or neither for piece `id`, keeping every other mark (decision 1074): an
        /// existing choice is changed in place, marks for profiles this Mac does not load included; with no choice the
        /// first mark starts from the judge's reading, else from nothing, so Compatible on a piece with no reading
        /// starts a choice.
        func markPieceStyle(_ profileID: String, as verdict: StyleVerdict?, of id: String) {
            guard let piece = pieces.first(where: { $0.id == id }) else { return }
            var typical: [String]
            var compatible: [String]
            if let choice = piece.style?.choice {
                typical = choice.typical
                compatible = choice.compatible
            } else {
                let ids = pieceStyleProfiles.map(\.id)
                typical = piece.style?.typicalProfiles(in: ids) ?? []
                compatible = piece.style?.compatibleProfiles(in: ids) ?? []
            }
            typical.removeAll { $0 == profileID }
            compatible.removeAll { $0 == profileID }
            switch verdict {
            case .typical: typical.append(profileID)
            case .compatible: compatible.append(profileID)
            case .off, nil: break
            }
            setPieceStyleChoice(typical: typical, compatible: compatible, of: id)
        }

        /// Clears the owner's choice for piece `id`, so the judge's reading, if any, shows again.
        func clearPieceStyleChoice(of id: String) {
            guard !isMovingHouse else {
                pieceStyleNotes[id] = StudioModel.houseMoving
                return
            }
            do {
                try pieceCatalog.setStyleChoice(nil, of: id)
                pieceStyleNotes[id] = nil
            } catch {
                pieceStyleNotes[id] = error.description
            }
            reloadPieces(readingPlacements: false)
        }

        // MARK: Judging

        /// The models the judge offers; empty with no judge.
        var styleJudgeModelNames: [String] { pieceStyleJudge?.modelNames ?? [] }

        /// Reads the owner's choice of model again, for the views; the piece sheet calls it on appear and whenever the
        /// defaults change, so a choice made in Settings shows at once (decision 1076).
        func refreshStyleJudgeModel() {
            let chosen = pieceStyleJudgeSetting.chosenModel(among: styleJudgeModelNames)
            if chosen != chosenStyleJudgeModel { chosenStyleJudgeModel = chosen }
        }

        /// Why the stored judge model judges nothing, when it cannot read images (decision 1073).
        var unusableStyleJudgeModel: String? {
            pieceStyleJudgeSetting.unusableChoice(among: styleJudgeModelNames)
        }

        /// Chooses the judge's model, the app setting judging on add waits for (decision 1069).
        func chooseStyleJudgeModel(_ name: String) {
            pieceStyleJudgeSetting.choose(name)
            refreshStyleJudgeModel()
        }

        /// Why Judge Style cannot judge piece `id` now, a sentence for its help; `nil` when it can (a model may still
        /// have to be chosen first).
        func judgeStyleBlock(for id: String) -> String? {
            guard pieceStyleJudge != nil else { return "No style judge is available in this launch." }
            guard let piece = pieces.first(where: { $0.id == id }) else { return "The piece is not in the catalog." }
            if judgingPieceIDs.contains(id) { return "The piece is being judged." }
            if isMovingHouse { return StudioModel.houseMoving }
            if piece.catalogEntryID == nil, piece.modelFile == nil {
                return "The piece has no photo and no model to judge its style from."
            }
            return nil
        }

        /// Judges piece `id` with `modelName`, or the chosen model, now: the piece sheet's Judge Style, which judges a
        /// current reading again and keeps the owner's choice above it. Choosing a model here saves it as the setting.
        func judgePieceStyle(_ id: String, modelName: String? = nil) {
            if let modelName { chooseStyleJudgeModel(modelName) }
            guard judgeStyleBlock(for: id) == nil, let model = modelName ?? chosenModelForJudging else { return }
            startJudging(id, modelName: model, rejudge: true)
        }

        /// After a piece is saved: judges it once when it is new, or when its model changed and its reading was the
        /// judge's, and only when the owner has chosen the judge's model; never a piece whose style the owner chose
        /// (decisions 1062 and 1069). Waits for a model being attached first.
        func judgeStyleAfterSave(_ id: String, isNew: Bool, modelChanged: Bool) {
            guard pieceStyleJudge != nil, let model = chosenModelForJudging,
                let piece = pieces.first(where: { $0.id == id }), piece.style?.choice == nil,
                isNew || (modelChanged && piece.style?.judged != nil)
            else { return }
            let attach = pendingAttach
            let task = Task { [weak self] in
                await attach?.value
                await self?.startJudging(id, modelName: model, rejudge: false)?.value
            }
            styleJudgingTasks.append(task)
        }

        /// The chosen model, when it is one the judge offers.
        var chosenModelForJudging: String? {
            pieceStyleJudgeSetting.chosenModel(among: styleJudgeModelNames)
        }

        /// Runs the pass over piece `id` off the main actor, drawing a model-only piece with `ModelPreview`.
        @discardableResult
        private func startJudging(_ id: String, modelName: String, rejudge: Bool) -> Task<Void, Never>? {
            guard !isStoppingToQuit, !isMovingHouse, let judge = pieceStyleJudge, !judgingPieceIDs.contains(id)
            else { return nil }
            judgingPieceIDs.insert(id)
            pieceStyleNotes[id] = nil
            let pass = PieceStyleJudgingPass(
                pieces: pieceCatalog, catalog: listingServices?.catalog, judge: judge, modelName: modelName,
                profiles: pieceStyleProfiles)
            let renderer = styleRenderer
            let task = Task { [weak self] in
                let summary = try? await pass.run(
                    pieceIDs: [id], rejudge: rejudge, includeOwnersChoice: rejudge, render: renderer)
                self?.judgingEnded(id, summary: summary)
            }
            styleJudgingTasks.append(task)
            return task
        }

        private func judgingEnded(_ id: String, summary: PieceStyleJudgingSummary?) {
            judgingPieceIDs.remove(id)
            guard let summary else {
                pieceStyleNotes[id] = "The catalog could not be read or written."
                return
            }
            if let refusal = summary.refusal {
                pieceStyleNotes[id] = refusal
            } else if summary.noSource.contains(id) {
                pieceStyleNotes[id] = "The piece has no photo on this Mac and no model to judge its style from."
            } else if let note = styleJudgingNote(for: id, summary: summary) {
                pieceStyleNotes[id] = note
            }
            reloadPieces(readingPlacements: false)
        }

        /// Why a pass gave piece `id` no reading, in the piece sheet's words, which Judge Styles of All Pieces… also
        /// tells (decision 1396); `nil` when it was judged, or left alone as current or the owner's.
        func styleJudgingNote(for id: String, summary: PieceStyleJudgingSummary) -> String? {
            if let kind = summary.failed[id] {
                PieceSheetText.judgeFailure(kind)
            } else if summary.unreadablePhotos.contains(id), !summary.judged.contains(id) {
                "The photo could not be read, and the piece has no model to judge instead."
            } else if summary.changedMeanwhile.contains(id) {
                "The piece's photo or model changed while it was judged; judge it again."
            } else {
                nil
            }
        }

        /// Waits for every judging call started, for tests and screenshots.
        func waitForStyleJudging() async {
            while let task = styleJudgingTasks.first {
                await task.value
                styleJudgingTasks.removeAll { $0 == task }
            }
        }

        /// `ModelPreview.upright` off the concurrency pool, since it may wait for USD (decision 1721).
        private nonisolated static func uprightPreview(of model: URL, in folder: URL) async -> ModelPreview? {
            await Task.detached(executorPreference: USDWork.executor) {
                ModelPreview.upright(modelAt: model, in: folder)
            }.value
        }

        /// A picture of a piece's model for the judge (decision 1062): `ModelPreview`'s angle without its front arrow,
        /// 512 by 512 pixels, written as a PNG to a temporary file.
        nonisolated static func renderForJudging(_ piece: Piece, model: URL) async -> URL? {
            let folder = FileManager.default.temporaryDirectory.appending(path: "atelier-style-\(UUID().uuidString)")
            // The upright copy is only needed to draw: the folder goes once the picture is written, and the pass
            // removes the picture once judged (decision 1076).
            defer { try? FileManager.default.removeItem(at: folder) }
            guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
                let preview = await uprightPreview(of: model, in: folder),
                let image = await preview.image(
                    turnedBy: 0, size: CGSize(width: 512, height: 512), scale: 1, showsArrow: false)
            else { return nil }
            let file = FileManager.default.temporaryDirectory.appending(path: "atelier-style-\(UUID().uuidString).png")
            return ModelPreview.writePNG(image, to: file) ? file : nil
        }
    }
#endif
