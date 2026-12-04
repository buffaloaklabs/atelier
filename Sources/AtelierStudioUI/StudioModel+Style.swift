#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The layout's style: the inspector's and the Layout menu's style picker, and the inspector's style fit section
    /// (decisions 285 and 286).
    extension StudioModel {
        /// The design profiles a style may be chosen from, by title: the playbook's, not the owner's personal profile,
        /// which goes into every prompt rather than being a style.
        public var styleChoices: [DesignProfile] {
            (playbook?.profiles ?? []).sorted { ($0.title, $0.id) < ($1.title, $1.id) }
        }

        /// The profile ID the active layout's provenance names; `nil` for none.
        public var activeStyleID: String? {
            session?.layout.provenance.profileID
        }

        /// The active layout's style for people: the profile's title, "None", or the ID with "(unknown)" when the
        /// playbook does not hold it, in which case the layout is judged as none.
        public var activeStyleName: String {
            guard let id = activeStyleID else { return "None" }
            return session?.profile?.title ?? StudioModel.unknownStyleName(id)
        }

        /// "art-deco (unknown)".
        nonisolated static func unknownStyleName(_ id: String) -> String {
            "\(id) (unknown)"
        }

        /// Whether the style may be changed: a layout is open, the window is not in Compare All, no drag is under way
        /// and no repair or Improve sheet is up, as for the other edits.
        public var canChangeStyle: Bool {
            session != nil && mode == .edit && !isDragging && repairProposal == nil && improvementProposal == nil
        }

        /// Gives the active layout the style `profileID` (`nil` for none) as one undoable step, "Change Style", which
        /// rescores it under that profile. Nothing when the layout already has it or the style may not change.
        public func setStyle(_ profileID: String?) async {
            guard canChangeStyle else { return }
            // Compared inside the commit, after the edits queued before it, as a nudge reads its item.
            await apply(computing: { session in
                session.layout.provenance.profileID == profileID ? nil : .setProfile(profileID: profileID)
            })
        }

        /// The profile the style fit section measures: the active layout's own, else the one chosen there.
        public var fitProfile: DesignProfile? {
            if let profile = session?.profile { return profile }
            guard let id = fitProfileID else { return nil }
            return styleChoices.first { $0.id == id }
        }

        /// The active layout's fit to `fitProfile`, measured by Core once per layout and profile. It reads the session's
        /// layout, not a drag's preview, so during a drag it holds its last value until the release lands (decision
        /// 286).
        public var styleFit: ProfileFit? {
            guard let session, let profile = fitProfile else { return nil }
            if let cached = fitCache, cached.profileID == profile.id, cached.layout == session.layout {
                return cached.fit
            }
            let fit = ProfileFit.measure(session.layout, in: session.room, profile: profile)
            fitCache = (session.layout, profile.id, fit)
            return fit
        }

        /// The findings the active layout's profile defers, one line each as `atelier check --profile` lists them; from
        /// the session's report, so they too hold during a drag.
        public var deferralLines: [String] {
            (session?.report.deferrals ?? []).map(StyleFitText.deferralLine)
        }
    }
#endif
