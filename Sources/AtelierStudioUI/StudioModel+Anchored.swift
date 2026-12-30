#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Send to Vision Pro's second destination, Anchored in the room (decision 526): pairing, then a session that sends
    /// the active layout as each edit is committed, through a `SendCoalescer`, until Stop, another room, the window's
    /// close, the quit or the headset ends it.
    extension StudioModel {
        /// The session on, which the toolbar names.
        struct AnchoredSessionInfo: Equatable {
            var roomSlug: String
            var variant: String
            var headsetName: String
        }

        /// What the toolbar says under the session when the headset's Drawing Room is too old to show finishes.
        static let olderHeadsetNote = "This Vision Pro's Drawing Room is older and does not show finishes."

        /// The key the destination is remembered under (ruling 17).
        static let sendAnchoredKey = "SendAnchored"

        /// The destination remembered, Apple's viewer unless Anchored in the room was chosen last.
        var rememberedDestination: SendState.Destination {
            sendOptions.bool(forKey: StudioModel.sendAnchoredKey) == true ? .anchored : .applesViewer
        }

        /// The anchored viewer, made on first use (`makeAnchoredViewer`), so a launch that never sends makes none.
        func anchoredViewer() -> any AnchoredViewerSending {
            if let anchoredViewerIfMade { return anchoredViewerIfMade }
            let made = makeAnchoredViewer()
            made.sessionEnded = { [weak self] words in self?.anchoredSessionEnded(words) }
            made.heard = { [weak self] said in self?.heardFromHeadset(said) }
            anchoredViewerIfMade = made
            return made
        }

        /// The Send sheet's segmented choice: remembered, and the active layout sent to the destination chosen.
        func chooseDestination(_ destination: SendState.Destination) async {
            guard var state = sendState, !state.isBusy, state.destination != destination else { return }
            sendOptions.set(destination == .anchored, forKey: StudioModel.sendAnchoredKey)
            state.destination = destination
            sendState = state
            if case .confirmingInvalid = state.phase { return }
            switch destination {
            case .anchored:
                await startAnchored()
            case .applesViewer:
                await stopAnchoredSession(keepingSheet: true)
                sendState?.phase = .exporting
                await exportAndSend()
            }
        }

        /// Pairs under the code typed, once it is six digits after spaces and dashes are dropped, then connects.
        func submitPairingCode(_ typed: String) async {
            guard case .pairing? = sendState?.phase else { return }
            let digits = typed.filter { $0 != " " && $0 != "-" }
            guard digits.utf8.count == 6, digits.utf8.allSatisfy({ (48...57).contains($0) }) else {
                sendState?.phase = .pairing(error: SendSheetText.malformedCode)
                return
            }
            sendState?.phase = .connecting
            let viewer = anchoredViewer()
            let task = Task { () -> Result<String, AnchoredViewerError> in
                do throws(AnchoredViewerError) {
                    return .success(try await viewer.pair(code: digits))
                } catch {
                    return .failure(error)
                }
            }
            anchoredTask = task
            let result = await task.value
            anchoredTask = nil
            guard sendState?.phase == .connecting else { return }
            if case .failure(let failure) = result {
                sendState?.phase = Self.phase(for: failure)
                return
            }
            await connectAnchored(viewer)
        }

        /// Stop: ends the session, sends nothing more, and closes the sheet when it shows the session.
        func stopAnchoredSession() async {
            await stopAnchoredSession(keepingSheet: false)
        }

        /// Layout > Unpair Vision Pro: ends any session and forgets the paired headset. With none paired it says so: the
        /// menu item stays on, since only the viewer, made on first use, knows whether one is (decision 1970).
        func unpairVisionPro() {
            guard sendState?.isBusy != true else { return }
            let viewer = anchoredViewer()
            let wasPaired = viewer.pairedName != nil
            if anchoredSession != nil {
                endAnchoredSessionHere()
                Task { await viewer.stop() }
            }
            do {
                try viewer.unpair()
                if !wasPaired { notice = Notice(message: "No Vision Pro is paired.") }
            } catch {
                notice = Notice(message: "The Vision Pro could not be unpaired: \(error.localizedDescription)")
            }
        }

        /// Returns once every anchored send submitted has gone.
        func waitForAnchoredSends() async {
            await anchoredSender?.waitUntilIdle()
        }

        /// Starts the anchored destination: pairing first when no headset is paired, else connecting; a session
        /// already on for this room takes the active layout.
        func startAnchored() async {
            guard let state = sendState, state.destination == .anchored else { return }
            let viewer = anchoredViewer()
            if let info = anchoredSession, info.roomSlug == state.roomSlug, viewer.isConnected {
                anchoredSession?.variant = state.variant
                sendState?.phase = .anchored(info.headsetName)
                sendActiveLayoutAnchored()
                return
            }
            guard viewer.pairedName != nil else {
                sendState?.phase = .pairing(error: nil)
                return
            }
            await connectAnchored(viewer)
        }

        /// The anchored session's layout or room changed: sends it, when it is the session's.
        func anchoredLayoutChanged(room slug: String, variant: String) {
            spokenLayoutChanged(room: slug, variant: variant)
            guard let info = anchoredSession, info.roomSlug == slug, info.variant == variant else { return }
            sendActiveLayoutAnchored()
        }

        /// A layout of the session's room was chosen, or the room was read again from its files (decision 1985): the
        /// session follows it, and what changed is sent. Another room ends the session.
        func anchoredSelectionChanged() {
            if let lost = spoken.lost, lost.roomSlug != selectedRoom { headsetGivenUp() }
            guard let info = anchoredSession else { return }
            guard let selectedRoom, selectedRoom == info.roomSlug else {
                endAnchoredSessionHere()
                headsetGivenUp()
                notice = Notice(message: SendSheetText.anotherRoomEnded(info.headsetName))
                let viewer = anchoredViewer()
                Task { await viewer.stop() }
                return
            }
            guard let activeVariant else { return }
            anchoredSession?.variant = activeVariant
            sendActiveLayoutAnchored()
        }

        /// Closes the anchored session, if one is on, waiting at most `bound`.
        func closeAnchoredSession(bound: Duration) async {
            guard anchoredSession != nil, let viewer = anchoredViewerIfMade else { return }
            endAnchoredSessionHere()
            let (ended, signal) = AsyncStream.makeStream(of: Void.self)
            Task {
                await viewer.stop()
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

        // MARK: Private

        private func connectAnchored(_ viewer: any AnchoredViewerSending) async {
            guard let state = sendState else { return }
            sendState?.phase = .connecting
            // One connection at a time: the search for a lost headset ends first, and goes on if this fails.
            anchoredConnectNumber += 1
            let number = anchoredConnectNumber
            await holdSearchForHeadset()
            // Canceled, and perhaps tried again, which makes the connection in this one's place.
            guard number == anchoredConnectNumber else { return }
            guard sendState?.phase == .connecting else { return resumeSearchForHeadset() }
            let task = Task { () -> Result<String, AnchoredViewerError> in
                do throws(AnchoredViewerError) {
                    return .success(try await viewer.start())
                } catch {
                    return .failure(error)
                }
            }
            anchoredTask = task
            let result = await task.value
            // Tried again meanwhile: the phase, the task and the viewer are the newer connection's.
            guard number == anchoredConnectNumber else { return }
            anchoredTask = nil
            guard sendState?.phase == .connecting, sendState?.destination == .anchored else {
                if case .success = result { await viewer.stop() }
                resumeSearchForHeadset()
                return
            }
            switch result {
            case .failure(let error):
                sendState?.phase = Self.phase(for: error)
                resumeSearchForHeadset()
            case .success(let name):
                spoken.resumes = nil
                sendState?.phase = .anchored(name)
                openAnchored(viewer, name: name, roomSlug: state.roomSlug, variant: state.variant)
            }
        }

        /// The session with the headset is on: the layout is sent to it, and each edit after.
        func openAnchored(_ viewer: any AnchoredViewerSending, name: String, roomSlug: String, variant: String) {
            anchoredSession = AnchoredSessionInfo(roomSlug: roomSlug, variant: variant, headsetName: name)
            // The sender before, if any, sends nothing more (decision 532).
            anchoredSender?.cancel()
            anchoredSessionNumber += 1
            let number = anchoredSessionNumber
            anchoredSender = SendCoalescer { [weak self] payload in
                await self?.deliverAnchored(payload, through: viewer, session: number)
            }
            lastAnchoredPayload = nil
            anchoredImagesAsked = nil
            anchoredFinishesNote = nil
            sendActiveLayoutAnchored()
        }

        /// The catalog was read again (`reloadPieces`): the session's layout is sent again when what the headset draws of
        /// it changed, a rug piece's image or a piece's model (decisions 846 and 1986).
        func anchoredPiecesChanged() {
            sendActiveLayoutAnchored()
        }

        /// Submits the session's layout as it stands, unless it is what was sent last.
        func sendActiveLayoutAnchored() {
            guard let info = anchoredSession, let anchoredSender,
                let session = sessions[StudioModel.key(info.roomSlug, info.variant)]
            else { return }
            // The changes not kept stand in it; until they are worked out on an edit just made, nothing is sent.
            let changed: ChangeSession.Composed?
            switch spokenRoomToSend(room: info.roomSlug, variant: info.variant, session: session) {
            case .layout: changed = nil
            case .composed(let composed): changed = composed
            case .later: return
            }
            let layout = changed?.layout ?? session.layout
            var images = VisionExport.anchoredImages(
                room: session.room.room, layout: layout, pieces: pieces, library: surfaceImageLibrary)
            var models = VisionExport.pieceModels(for: layout, in: PieceCatalog(house: house)).models
            for piece in spoken.session?.changes.compactMap(\.product) ?? []
            where changed?.pieces.contains(where: { $0.id == piece.item.piece.id }) == true {
                switch piece.item.look {
                case .model(_, _, _, let file): models[piece.item.piece.id] = file
                case .picture(let picture, let quarterTurns, let file):
                    let image = SurfaceImage(
                        digest: SHA256Digest.hex(of: picture.bytes), fileExtension: picture.fileExtension,
                        quarterTurns: quarterTurns)
                    images.files[image.fileName] = file
                    images.pieceImages[piece.item.piece.id] = image
                case .box, nil: break
                }
            }
            let payload = AnchoredPayload(
                room: session.room.room, layout: layout,
                name: "\(roomName(info.roomSlug)) – \(layoutName(info.variant, inRoom: info.roomSlug))",
                invalidSummary: VisionExport.invalidSummary(
                    changed == nil ? session.report : spoken.report ?? session.report),
                pieceModels: models, imageFiles: images.files, pieceImages: images.pieceImages,
                proposed: changed?.proposed ?? [], takesChanges: takesSpokenChanges)
            guard payload != lastAnchoredPayload else { return }
            lastAnchoredPayload = payload
            anchoredSender.submit(payload)
        }

        private func deliverAnchored(
            _ payload: AnchoredPayload, through viewer: any AnchoredViewerSending, session number: Int
        ) async {
            let payload = await downloadingImages(of: payload)
            do throws(AnchoredViewerError) {
                let shown = try await viewer.send(payload)
                guard anchoredSession != nil, number == anchoredSessionNumber else { return }
                spoken.fruitlessReturns = 0
                anchoredFinishesNote =
                    !shown.drawsFinishes && Self.paints(payload) ? Self.olderHeadsetNote : nil
                if !shown.notes.isEmpty { notice = Notice(message: shown.notes.joined(separator: " ")) }
            } catch {
                // A late failure of an older session's send ends nothing now (decision 532).
                guard anchoredSession != nil, number == anchoredSessionNumber else { return }
                anchoredSessionEnded(Self.words(for: error))
                // The link may be sound, a model that could not be read say: closed, so that the headset does not go on
                // saying it is connected (decision 1989).
                await viewer.stop()
            }
        }

        /// The images the payload's scene names, each once: the proposed walls', the rugs' and the wall art's, never the
        /// floor's or a tiled one, which the scene's stripped copy does not name (`HeadsetSurfaces`, decision 1186), so
        /// iCloud Drive is not asked for them.
        private static func namedImages(of payload: AnchoredPayload) -> [SurfaceImage] {
            var seen: Set<String> = []
            let walls = RoomSurfaces.proposedWallFinishes(room: payload.room, layout: payload.layout)
                .compactMap(\.finish.image)
            let pieces = payload.pieceImages.keys.sorted().compactMap { payload.pieceImages[$0] }
            return (walls + pieces).filter { $0.tile == nil && seen.insert($0.fileName).inserted }
        }

        /// Whether the headset would paint anything of the payload (decision 844): a rug's image, or a proposed wall
        /// with a color or an untiled image, as the stripped copy leaves it (decision 1186).
        private static func paints(_ payload: AnchoredPayload) -> Bool {
            !payload.pieceImages.isEmpty
                || RoomSurfaces.proposedWallFinishes(room: payload.room, layout: payload.layout).contains {
                    $0.finish.color != nil || $0.finish.image.map { $0.tile == nil } == true
                }
        }

        /// When the set of images the payload names differs from the set asked for last in this session, asks iCloud
        /// Drive for them by name, waits at most `imageDownloadWait`, and adds each file that has arrived; otherwise
        /// the payload as it is, so an edit that names no new image never waits (decision 846).
        private func downloadingImages(of payload: AnchoredPayload) async -> AnchoredPayload {
            let named = Self.namedImages(of: payload)
            let names = Set(named.map(\.fileName))
            guard names != anchoredImagesAsked else { return payload }
            anchoredImagesAsked = names
            guard !named.isEmpty else { return payload }
            let library = surfaceImageLibrary
            try? await houseCloud.download(
                files: named.map { library.url.appending(path: $0.fileName) }, timeout: Self.imageDownloadWait)
            var payload = payload
            for image in named where payload.imageFiles[image.fileName] == nil {
                if case .success(let url) = library.fileURL(for: image) { payload.imageFiles[image.fileName] = url }
            }
            return payload
        }

        /// The headset or the link ended the session: why, in words; nil after a stop asked here.
        func anchoredSessionEnded(_ words: String?) {
            guard let words, let info = anchoredSession else { return }
            endAnchoredSessionHere()
            lookForHeadset(info)
            notice = Notice(message: SendSheetText.sessionEnded(info.headsetName, words))
            if sendState?.destination == .anchored, case .anchored = sendState?.phase {
                sendState?.phase = .failed(words)
            }
        }

        /// Forgets the session here: no more sends, nothing waiting.
        private func endAnchoredSessionHere() {
            anchoredSessionNumber += 1
            anchoredSender?.cancel()
            anchoredSender = nil
            anchoredSession = nil
            lastAnchoredPayload = nil
            anchoredImagesAsked = nil
            anchoredFinishesNote = nil
        }

        private func stopAnchoredSession(keepingSheet: Bool) async {
            anchoredTask?.cancel()
            defer { headsetGivenUp() }
            guard anchoredSession != nil, let viewer = anchoredViewerIfMade else { return }
            endAnchoredSessionHere()
            await viewer.stop()
            if !keepingSheet, sendState?.destination == .anchored { sendState = nil }
        }

        static func phase(for error: AnchoredViewerError) -> SendState.Phase {
            switch error {
            case .noHeadset: .noAnchoredHeadset
            case .notPaired: .pairing(error: nil)
            case .wrongCode: .pairing(error: SendSheetText.wrongCode)
            case .pairingNotOffered: .pairing(error: SendSheetText.pairingNotOffered)
            case .versionMismatch(let words), .failed(let words): .failed(words)
            case .canceled: .canceled
            }
        }

        static func words(for error: AnchoredViewerError) -> String {
            switch error {
            case .noHeadset: SendSheetText.noAnchoredHeadset
            case .notPaired: SendSheetText.pairingPrompt
            case .wrongCode: SendSheetText.wrongCode
            case .pairingNotOffered: SendSheetText.pairingNotOffered
            case .versionMismatch(let words), .failed(let words): words
            case .canceled: SendSheetText.canceled
            }
        }
    }
#endif
