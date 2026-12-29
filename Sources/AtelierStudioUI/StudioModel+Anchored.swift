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
            guard let info = anchoredSession, info.roomSlug == slug, info.variant == variant else { return }
            sendActiveLayoutAnchored()
        }

        /// Another layout of the session's room was chosen: the session follows it. Another room ends the session.
        func anchoredSelectionChanged() {
            guard let info = anchoredSession else { return }
            guard let selectedRoom, selectedRoom == info.roomSlug else {
                endAnchoredSessionHere()
                notice = Notice(message: SendSheetText.anotherRoomEnded(info.headsetName))
                let viewer = anchoredViewer()
                Task { await viewer.stop() }
                return
            }
            guard let activeVariant, activeVariant != info.variant else { return }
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
            let task = Task { () -> Result<String, AnchoredViewerError> in
                do throws(AnchoredViewerError) {
                    return .success(try await viewer.start())
                } catch {
                    return .failure(error)
                }
            }
            anchoredTask = task
            let result = await task.value
            anchoredTask = nil
            guard sendState?.phase == .connecting, sendState?.destination == .anchored else {
                if case .success = result { await viewer.stop() }
                return
            }
            switch result {
            case .failure(let error):
                sendState?.phase = Self.phase(for: error)
            case .success(let name):
                anchoredSession = AnchoredSessionInfo(
                    roomSlug: state.roomSlug, variant: state.variant, headsetName: name)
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
                sendState?.phase = .anchored(name)
                sendActiveLayoutAnchored()
            }
        }

        /// The catalog changed in a way the headset may draw, a rug piece's image say: the session's layout is sent
        /// again when its payload changed (decision 846).
        func anchoredPiecesChanged() {
            sendActiveLayoutAnchored()
        }

        /// Submits the session's layout as it stands, unless it is what was sent last.
        private func sendActiveLayoutAnchored() {
            guard let info = anchoredSession, let anchoredSender,
                let session = sessions[StudioModel.key(info.roomSlug, info.variant)]
            else { return }
            let images = VisionExport.anchoredImages(
                room: session.room.room, layout: session.layout, pieces: pieces, library: surfaceImageLibrary)
            let payload = AnchoredPayload(
                room: session.room.room, layout: session.layout,
                name: "\(info.roomSlug) – \(layoutName(info.variant, inRoom: info.roomSlug))",
                invalidSummary: VisionExport.invalidSummary(session.report),
                pieceModels: VisionExport.pieceModels(for: session.layout, in: PieceCatalog(house: house)).models,
                imageFiles: images.files, rugImages: images.rugImages)
            // A piece's model changed is sent again too (decision 532), and an image changed (decision 846).
            if let last = lastAnchoredPayload, last.room == payload.room, last.layout == payload.layout,
                last.name == payload.name, last.pieceModels == payload.pieceModels,
                last.imageFiles == payload.imageFiles, last.rugImages == payload.rugImages
            {
                return
            }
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
                anchoredFinishesNote =
                    !shown.drawsFinishes && Self.paints(payload) ? Self.olderHeadsetNote : nil
                if !shown.notes.isEmpty { notice = Notice(message: shown.notes.joined(separator: " ")) }
            } catch {
                // A late failure of an older session's send ends nothing now (decision 532).
                guard anchoredSession != nil, number == anchoredSessionNumber else { return }
                anchoredSessionEnded(Self.words(for: error))
            }
        }

        /// The images the payload's scene names, each once: the proposed walls' and the rugs', never the floor's or a
        /// tiled one, which the scene's stripped copy does not name (`HeadsetSurfaces`, decision 1186), so iCloud
        /// Drive is not asked for them.
        private static func namedImages(of payload: AnchoredPayload) -> [SurfaceImage] {
            var seen: Set<String> = []
            let walls = RoomSurfaces.proposedWallFinishes(room: payload.room, layout: payload.layout)
                .compactMap(\.finish.image)
            let rugs = payload.rugImages.keys.sorted().compactMap { payload.rugImages[$0] }
            return (walls + rugs).filter { $0.tile == nil && seen.insert($0.fileName).inserted }
        }

        /// Whether the headset would paint anything of the payload (decision 844): a rug's image, or a proposed wall
        /// with a color or an untiled image, as the stripped copy leaves it (decision 1186).
        private static func paints(_ payload: AnchoredPayload) -> Bool {
            !payload.rugImages.isEmpty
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
