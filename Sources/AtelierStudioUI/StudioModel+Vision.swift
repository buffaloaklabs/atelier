#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// Where the Send sheet's Ceiling and See-through walls are remembered (ruling 14): the app's defaults in the app's
    /// own launch, else memory alone, which the window forgets, so a test reads and writes none of the owner's settings
    /// (decision 399).
    @MainActor
    final class SendOptionMemory {
        private let defaults: UserDefaults?
        private var values: [String: Bool] = [:]

        /// Memory alone.
        init() {
            defaults = nil
        }

        /// `defaults`, which keeps the toggles from one launch to the next.
        init(defaults: UserDefaults) {
            self.defaults = defaults
        }

        /// Whether the toggles outlive the window.
        var isPersistent: Bool { defaults != nil }

        /// The value set under `key`, or `nil` when none is.
        func bool(forKey key: String) -> Bool? {
            guard let defaults else { return values[key] }
            return defaults.object(forKey: key) as? Bool
        }

        func set(_ value: Bool, forKey key: String) {
            if let defaults { defaults.set(value, forKey: key) } else { values[key] = value }
        }
    }

    /// Send to Vision Pro and File > Export USDZ… (decisions 392 to 394, 397 and 402): the active layout as it stands
    /// exported with a ceiling and its pieces' models under the house's `exports/` and sent to a headset; Quick Look
    /// opens only from the Send sheet's button.
    extension StudioModel {
        /// The Send sheet's state; `nil` when it is down.
        struct SendState: Equatable {
            /// Where the room goes (ruling 17): Apple's viewer, as a file, or the anchored session (decision 526).
            enum Destination: Equatable {
                case applesViewer
                case anchored
            }

            enum Phase: Equatable {
                /// The layout fails a hard rule: "fails 1 hard rule (Door swing clear)". Nothing is written until the
                /// person says Send Anyway (ruling 15).
                case confirmingInvalid(String)
                case exporting
                /// The file could not be written: why.
                case exportFailed(String)
                case sending
                case sent(SendResult)
                /// No Vision Pro was remembered and none is on Mac Virtual Display.
                case noHeadset
                /// A headset was tried and refused the room: why.
                case failed(String)
                /// The person canceled the send.
                case canceled
                /// No Vision Pro is paired: the code is asked for, with why the last one failed.
                case pairing(error: String?)
                /// Pairing or connecting to the paired Vision Pro.
                case connecting
                /// The anchored session is on, with the Vision Pro's name.
                case anchored(String)
                /// No Vision Pro running Drawing Room was found.
                case noAnchoredHeadset
            }

            var phase: Phase
            var destination: Destination = .applesViewer
            /// The room's slug and the layout's name, which the sheet names.
            var roomSlug: String
            var variant: String
            /// The file written, once it is.
            var file: URL?
            /// The export's notes and the plan's: pieces drawn as boxes, and why.
            var notes: [String] = []
            var includeCeiling: Bool
            var seeThroughWalls: Bool
            /// The invalid banner's words, carried by the sheet once an invalid layout is sent anyway.
            var invalidBanner: String?

            /// Whether an export or a send is under way, which holds the toggles and the sheet's buttons.
            var isBusy: Bool {
                switch phase {
                case .exporting, .sending, .connecting: true
                default: false
                }
            }
        }

        /// The keys the Send sheet's toggles are remembered under (ruling 14).
        static let sendCeilingKey = "SendIncludesCeiling"
        static let sendSeeThroughKey = "SendSeeThroughWalls"

        /// Whether the layouts may be chosen in the Layout menu: they are listed, no drag is under way, the style gallery
        /// is not up, the window is not in Compare All, whose table and pinned plans choose what they show, and the
        /// Send sheet, which names the layout it sent, and the finish and covering sheets, whose forms belong to the
        /// layout they opened over, and the closets' two sheets are down (decisions 398, 768, 888, 1325 and 1440).
        var canChooseLayout: Bool {
            !variants.isEmpty && !isDragging && mode == .edit && !showsStyleGallery && sendState == nil
                && finishSheet == nil && coveringSheet == nil && closetAttachRequest == nil && foundClosetRequest == nil
                && closetSheet == nil
                && builtInSheet == nil && !showsLayoutSheet
        }

        /// A layout is open, the terms of `canChangeStyle` hold, and no other sheet is up.
        var canSend: Bool {
            canChangeStyle && sendState == nil && sheetBlock(besides: nil) == nil
        }

        /// Opens the Send sheet over the active layout: asks first when it is invalid (ruling 15), else exports and
        /// sends.
        func sendToVisionPro() async {
            guard canSend, let session, let selectedRoom else { return }
            let summary = VisionExport.invalidSummary(session.report)
            sendState = SendState(
                phase: summary.map(SendState.Phase.confirmingInvalid) ?? .exporting, roomSlug: selectedRoom,
                variant: session.variant, includeCeiling: rememberedCeiling, seeThroughWalls: rememberedSeeThrough,
                invalidBanner: InspectorText.invalidBanner(session.report))
            sendState?.destination = rememberedDestination
            guard summary == nil else { return }
            await sendToDestination()
        }

        /// Sends to the destination chosen: the anchored session, or the file to Apple's viewer.
        private func sendToDestination() async {
            if sendState?.destination == .anchored {
                await startAnchored()
            } else {
                sendState?.phase = .exporting
                await exportAndSend()
            }
        }

        /// After the invalid question: exports and sends all the same.
        func sendAnyway() async {
            guard case .confirmingInvalid? = sendState?.phase else { return }
            await sendToDestination()
        }

        /// Whether the sheet's send ended without reaching a headset, so it can be tried again.
        var canSendAgain: Bool {
            switch sendState?.phase {
            case .exportFailed, .noHeadset, .noAnchoredHeadset, .failed, .canceled: true
            default: false
            }
        }

        /// Try Again: the send made again to the destination chosen, once the headset is on or the file can be written
        /// (decision 1826).
        func sendAgain() async {
            guard canSendAgain else { return }
            await sendToDestination()
        }

        /// Sends the file again to the device the person picked, remembering it once it connects.
        func send(to picked: PickedDevice) async {
            guard let state = sendState, !state.isBusy, let payload = lastSendPayload,
                payload.file == state.file
            else { return }
            await deliver(payload, to: picked)
        }

        /// Choose Vision Pro…: the system's device picker, or a stand-in's made-up device.
        func chooseVisionPro() async {
            guard let state = sendState, !state.isBusy else { return }
            if spatialSender().usesSystemPicker {
                showsDevicePicker = true
            } else {
                await send(to: PickedDevice(description: StandInSpatialPreview.deviceWords, endpoint: nil))
            }
        }

        /// Ceiling and See-through walls: remembered, and the file is written and sent again.
        func setSendOptions(includeCeiling: Bool? = nil, seeThroughWalls: Bool? = nil) async {
            guard var state = sendState, !state.isBusy else { return }
            if case .confirmingInvalid = state.phase { return }
            if let includeCeiling {
                state.includeCeiling = includeCeiling
                sendOptions.set(includeCeiling, forKey: StudioModel.sendCeilingKey)
            }
            if let seeThroughWalls {
                state.seeThroughWalls = seeThroughWalls
                sendOptions.set(seeThroughWalls, forKey: StudioModel.sendSeeThroughKey)
            }
            guard state != sendState else { return }
            state.phase = .exporting
            sendState = state
            await exportAndSend()
        }

        /// Cancel, while a send is under way: ends it, closing the session it was connecting, and says so; the file and
        /// Choose Vision Pro… stay offered (decision 397).
        func cancelSend() {
            if sendState?.phase == .connecting {
                anchoredTask?.cancel()
                sendState?.phase = .canceled
                return
            }
            guard sendState?.phase == .sending else { return }
            sendTask?.cancel()
            sendTask = nil
            sendGeneration += 1
            sendState?.phase = .canceled
        }

        /// Layout > Forget Vision Pro: deletes the remembered Vision Pro, so the next send tries Mac Virtual Display's
        /// alone and then offers the picker (decision 401). Says why in `notice` when the file cannot be deleted.
        func forgetVisionPro() {
            guard let rememberedVisionPro, sendState?.isBusy != true else { return }
            do {
                try rememberedVisionPro.forget()
            } catch {
                notice = Notice(message: "The Vision Pro could not be forgotten: \(error.localizedDescription)")
            }
            refreshRememberedVisionPro()
        }

        /// Reads again whether a Vision Pro is remembered: after a send, which may have remembered one, and a forget.
        func refreshRememberedVisionPro() {
            let remembers = rememberedVisionPro?.remembersOne == true
            if remembersVisionPro != remembers { remembersVisionPro = remembers }
        }

        /// Closes the sheet; the session, if one is open, stays until the next send, the window's close or the quit.
        func dismissSend() {
            guard sendState?.isBusy != true else { return }
            sendState = nil
            showsDevicePicker = false
        }

        /// File > Export USDZ…: the same export as a send, at `url`. Says "Exported <name>." in `notice`, with its notes
        /// and Show in Finder, or why it failed (decision 402); returns whether it wrote the file.
        @discardableResult
        func exportUSDZ(to url: URL) async -> Bool {
            guard let session, let selectedRoom else { return false }
            let room = session.room.room
            let layout = session.layout
            await downloadImages(room: room, layout: layout)
            let plan = VisionExport.plan(
                house: house, roomSlug: selectedRoom, variant: session.variant, layout: layout,
                report: session.report, catalog: PieceCatalog(house: house), room: room,
                includeCeiling: rememberedCeiling, seeThroughWalls: rememberedSeeThrough)
            let options = Self.exportOptions(plan)
            let result = await Task.detached(executorPreference: USDWork.executor) {
                StudioModel.write(room: room, layout: layout, to: url, options: options)
            }
            .value
            switch result {
            case .success(let notes):
                let words = (["Exported \(url.lastPathComponent)."] + plan.notes + notes).joined(separator: " ")
                notice = Notice(message: words, revealedFile: url)
                return true
            case .failure(let failure):
                notice = Notice(message: "The USDZ file could not be written: \(failure.words)")
                return false
            }
        }

        /// The exporter's options for `plan`: its ceiling, walls, models and images.
        nonisolated static func exportOptions(_ plan: VisionExport) -> USDExportOptions {
            USDExportOptions(
                includeCeiling: plan.includeCeiling, wallOpacity: plan.wallOpacity, pieceModels: plan.pieceModels,
                imageFiles: plan.imageFiles, pieceImages: plan.pieceImages)
        }

        /// How long a send or Export USDZ… waits for the images it names before it draws the rest in their colors.
        static let imageDownloadWait: Duration = .seconds(10)

        /// Asks iCloud Drive for the images the floor, the walls, the rugs and the wall art show, by name, before an
        /// export reads them, and waits at most `imageDownloadWait` (decisions 825 and 1194). A failure or a timeout is ignored: an image still
        /// missing is drawn in its color, and the exporter says so.
        func downloadImages(room: Room, layout: Layout) async {
            let pieces =
                layout.items.contains { $0.pieceID != nil } ? ((try? PieceCatalog(house: house).pieces()) ?? []) : []
            let named = VisionExport.namedImages(room: room, layout: layout, pieces: pieces)
            guard !named.isEmpty else { return }
            let folder = surfaceImageLibrary.url
            try? await houseCloud.download(
                files: named.map { folder.appending(path: $0.fileName) }, timeout: Self.imageDownloadWait)
        }

        /// Closes the send session, if one is open, waiting at most `bound` (decision 394).
        func closeSendSession(bound: Duration = .seconds(3)) async {
            sendTask?.cancel()
            sendTask = nil
            anchoredTask?.cancel()
            await closeAnchoredSession(bound: bound)
            guard let sender = spatialSenderIfMade, sender.hasSession else { return }
            await Self.close(sender, bound: bound)
        }

        /// Closes `sender`'s session, waiting at most `bound`; a close that hangs is left to finish on its own.
        private static func close(_ sender: any SpatialPreviewSending, bound: Duration) async {
            let (ended, signal) = AsyncStream.makeStream(of: Void.self)
            Task {
                await sender.closeSession()
                signal.yield()
            }
            let deadline = Task {
                try? await Task.sleep(for: bound)
                signal.yield()
            }
            for await _ in ended { break }
            deadline.cancel()
            signal.finish()
        }

        /// Whether a send session is open, which the window's close and the quit close first.
        var hasSendSession: Bool {
            spatialSenderIfMade?.hasSession == true || anchoredSession != nil
        }

        /// The sender, made on the first send (`makeSpatialSender`), so a launch that never sends makes none.
        func spatialSender() -> any SpatialPreviewSending {
            if let spatialSenderIfMade { return spatialSenderIfMade }
            let made = makeSpatialSender()
            spatialSenderIfMade = made
            usesSystemPicker = made.usesSystemPicker
            return made
        }

        private var rememberedCeiling: Bool {
            sendOptions.bool(forKey: StudioModel.sendCeilingKey) ?? true
        }

        private var rememberedSeeThrough: Bool {
            sendOptions.bool(forKey: StudioModel.sendSeeThroughKey) ?? false
        }

        /// Writes the layout as it stands to `<house>/exports/<room>/<variant>.usdz` and sends it to the mirrored or
        /// remembered headset. Quick Look opens only from the sheet's button; a panel already open on the file is closed
        /// before it is replaced, since it would go on showing the old contents (decision 402).
        func exportAndSend() async {
            guard let state = sendState, let session, selectedRoom == state.roomSlug,
                session.variant == state.variant
            else {
                sendState?.phase = .exportFailed("The layout is no longer open.")
                return
            }
            let house = self.house
            let folder = [VisionExport.exportsURL(of: house).lastPathComponent, state.roomSlug]
            let room = session.room.room
            let layout = session.layout
            await downloadImages(room: room, layout: layout)
            let plan = VisionExport.plan(
                house: house, roomSlug: state.roomSlug, variant: state.variant, layout: layout,
                report: session.report, catalog: PieceCatalog(house: house), room: room,
                includeCeiling: state.includeCeiling, seeThroughWalls: state.seeThroughWalls)
            let options = Self.exportOptions(plan)
            let file = plan.file
            sendGeneration += 1
            let generation = sendGeneration
            if quickLookURL == file { quickLookURL = nil }
            let result = await Task.detached(executorPreference: USDWork.executor) {
                do throws(HouseError) {
                    try house.createFolder(folder)
                } catch {
                    return Result<[String], WriteFailure>.failure(WriteFailure(words: error.description))
                }
                return StudioModel.write(room: room, layout: layout, to: file, options: options)
            }.value
            guard generation == sendGeneration, sendState != nil else { return }
            switch result {
            case .failure(let failure):
                sendState?.file = nil
                sendState?.notes = plan.notes
                sendState?.phase = .exportFailed(failure.words)
                return
            case .success(let notes):
                sendState?.file = file
                sendState?.notes = plan.notes + notes
            }
            let payload = SendPayload(
                room: room, layout: layout, options: options, file: file,
                name: "\(state.roomSlug) – \(layoutName(state.variant, inRoom: state.roomSlug))")
            lastSendPayload = payload
            await deliver(payload, to: nil)
        }

        private func deliver(_ payload: SendPayload, to picked: PickedDevice?) async {
            sendGeneration += 1
            let generation = sendGeneration
            sendState?.phase = .sending
            let sender = spatialSender()
            let task = Task { () -> SendState.Phase in
                do throws(SendError) {
                    return .sent(try await sender.send(payload, to: picked))
                } catch {
                    switch error {
                    case .noHeadset: return .noHeadset
                    case .failed(let words): return .failed(words)
                    case .canceled: return .canceled
                    }
                }
            }
            sendTask = task
            let phase = await task.value
            guard generation == sendGeneration, sendState != nil else {
                // A cancel that lands after the send has connected but before this resumes drops a session that is open
                // in the headset under a sheet that says the send was canceled, so it is closed. A newer send under way
                // owns the sender's session, so it is left alone.
                if case .sent = phase, sendState == nil || sendState?.phase == .canceled, sender.hasSession {
                    await Self.close(sender, bound: .seconds(3))
                }
                return
            }
            sendTask = nil
            sendState?.phase = phase
            refreshRememberedVisionPro()
        }

        /// Why a write failed, in words.
        struct WriteFailure: Error, Sendable {
            var words: String
        }

        /// `USDExporter.export`, its notes or why it failed in words.
        nonisolated static func write(room: Room, layout: Layout, to url: URL, options: USDExportOptions)
            -> Result<[String], WriteFailure>
        {
            do {
                return .success(try USDExporter.export(room: room, layout: layout, to: url, options: options).notes)
            } catch let error as USDExportError {
                return .failure(WriteFailure(words: error.description))
            } catch let error as ValidationError {
                return .failure(WriteFailure(words: error.description))
            } catch {
                return .failure(WriteFailure(words: error.localizedDescription))
            }
        }
    }
#endif
