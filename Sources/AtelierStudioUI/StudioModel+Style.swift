#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The layout's style: the inspector's and the Layout menu's style picker, and the inspector's style fit section
    /// (decisions 285 and 286).
    extension StudioModel {
        /// The design profiles a style may be chosen from, each by its title: the playbook's, sorted by title, then the
        /// owner's personal profile when it loads (decision 293), which the picker, the Layout menu's Style submenu and
        /// the gallery all list from here.
        var styleChoices: [DesignProfile] {
            let shipped = (playbook?.profiles ?? []).sorted { ($0.title, $0.id) < ($1.title, $1.id) }
            // The personal profile, when `profiles(in:)` keeps it, is its last.
            return shipped + StudioModel.profiles(in: playbook).dropFirst(playbook?.profiles.count ?? 0)
        }

        /// The profile ID the active layout's provenance names; `nil` for none.
        var activeStyleID: String? {
            session?.layout.provenance.profileID
        }

        /// The active layout's style for people: the profile's title, "Your taste" for the owner's own
        /// (decision 1496), "None", or the ID with "(unknown)" when the
        /// playbook does not hold it, in which case the layout is judged as none.
        var activeStyleName: String {
            guard let id = activeStyleID else { return "None" }
            return session?.profile.map { PieceStyleText.title(of: $0, starts: true) }
                ?? StudioModel.unknownStyleName(id)
        }

        /// A layout's style where only its short ID fits, under the strip and in Compare All: the ID, but "your taste"
        /// for the owner's own profile, whose ID says nothing to them (decision 1496).
        func styleTag(_ profileID: String) -> String {
            guard let profile = styleChoices.first(where: { $0.id == profileID }), profile.kind == .personal else {
                return profileID
            }
            return PieceStyleText.title(of: profile, starts: false)
        }

        /// "made-up-style (unknown)".
        nonisolated static func unknownStyleName(_ id: String) -> String {
            "\(id) (unknown)"
        }

        /// Whether the style may be changed: a layout is open, the window is not in Compare All, no drag is under way
        /// and no repair or Improve sheet is up, as for the other edits.
        var canChangeStyle: Bool {
            session != nil && mode == .edit && !isDragging && repairProposal == nil && improvementProposal == nil
                && sendState == nil
        }

        /// Gives the active layout the style `profileID` (`nil` for none) as one undoable step, "Change Style", which
        /// rescores it under that profile. Nothing when the layout already has it or the style may not change.
        func setStyle(_ profileID: String?) async {
            guard canChangeStyle else { return }
            // Compared inside the commit, after the edits queued before it, as a nudge reads its item.
            await apply(computing: { session in
                session.layout.provenance.profileID == profileID ? nil : .setProfile(profileID: profileID)
            })
        }

        /// The profile the style fit section measures: the active layout's own, else the one chosen there.
        var fitProfile: DesignProfile? {
            if let profile = session?.profile { return profile }
            guard let id = fitProfileID else { return nil }
            return styleChoices.first { $0.id == id }
        }

        /// The active layout's fit to `fitProfile`, measured by Core once per layout and profile. It reads the session's
        /// layout, not a drag's preview, so during a drag it holds its last value until the release lands (decision
        /// 286).
        var styleFit: ProfileFit? {
            guard let session, let profile = fitProfile else { return nil }
            if let cached = fitCache, cached.profile == profile, cached.layout == session.layout {
                return cached.fit
            }
            let fit = ProfileFit.measure(session.layout, in: session.room, profile: profile)
            fitCache = (session.layout, profile, fit)
            return fit
        }

        /// The findings the active layout's profile defers, one line each as `atelier check --profile` lists them; from
        /// the session's report, so they too hold during a drag.
        var deferralLines: [String] {
            (session?.report.deferrals ?? []).map(StyleFitText.deferralLine)
        }

        // MARK: The style gallery

        /// Opens the style gallery (decision 289): reads the photo library again, so photos added since show, measures
        /// the layout's fit to every style off the main actor, and decodes the thumbnails the gallery shows first.
        /// Nothing when the style may not change, since the gallery is the style picker.
        func openStyleGallery() {
            guard canChangeStyle else { return }
            do throws(StylePhotoLibraryError) {
                photoLibrary = try StylePhotoLibrary.load(at: photoLibraryURL)
                photoLibraryError = nil
            } catch {
                photoLibrary = nil
                photoLibraryError = error.description
            }
            showsStyleGallery = true
            prepareGallery()
        }

        /// Closes the style gallery.
        func closeStyleGallery() {
            showsStyleGallery = false
        }

        /// Chooses a style from the gallery: the same undoable "Change Style" as the picker's, then closes it.
        func chooseGalleryStyle(_ profileID: String?) async {
            guard canChangeStyle else { return }
            showsStyleGallery = false
            await setStyle(profileID)
        }

        /// The photos the gallery shows for the profile `profileID` in the active room: up to three of the room's
        /// type, or of the living room for an `other` or unset room, labeled so. Empty with no library.
        func galleryPhotos(for profileID: String) -> StylePhotoSelection {
            let roomType = session?.room.room.roomType ?? .unspecified
            guard let photoLibrary else {
                let shown = StylePhotoSelection.photoRoomType(for: roomType)
                return StylePhotoSelection(photos: [], roomType: shown, isFallback: shown != roomType)
            }
            return photoLibrary.photos(profileID: profileID, roomType: roomType)
        }

        /// The gallery's short fit line for the profile `profileID`, in the style fit header's words ("5 of 8 targets
        /// met, mean miss 0.12"); "measuring…" until the fits of the layout shown are measured.
        func galleryFitLine(for profileID: String) -> String {
            guard let session, let fits = galleryFits, fits.layout == session.layout,
                fits.profiles == styleChoices, let fit = fits.fits[profileID]
            else { return "measuring…" }
            return StyleFitText.summary(fit)
        }

        /// The fits to every style, for one layout and the styles as the playbook then held them.
        struct GalleryFits: Equatable, Sendable {
            var layout: Layout
            var profiles: [DesignProfile]
            var fits: [String: ProfileFit]
        }

        /// Waits for the gallery's fits and first thumbnails; for a screenshot and tests.
        func waitForGallery() async {
            await galleryTask?.value
        }

        /// Measures the tendency readings once off the main actor and the fit to each style from them, then decodes
        /// the thumbnails of every style's photos.
        func prepareGallery() {
            guard let session else { return }
            let layout = session.layout
            let room = session.room
            let profiles = styleChoices
            let urls = profiles.flatMap { galleryPhotos(for: $0.id).photos.map(\.url) }
            let previous = galleryTask
            galleryTask = Task { [weak self] in
                await previous?.value
                if self?.galleryFits?.layout != layout || self?.galleryFits?.profiles != profiles {
                    let fits = await Task.detached(priority: .userInitiated) {
                        let readings = TendencyReadings.measure(layout, in: room)
                        var fits: [String: ProfileFit] = [:]
                        for profile in profiles {
                            fits[profile.id] = ProfileFit.fit(readings, profile: profile, constants: room.constants)
                        }
                        return fits
                    }.value
                    self?.galleryFits = GalleryFits(layout: layout, profiles: profiles, fits: fits)
                }
                guard let images = self?.photoImages else { return }
                await withTaskGroup(of: Void.self) { group in
                    for url in urls { group.addTask { await images.loadThumbnail(url) } }
                }
            }
        }
    }
#endif
