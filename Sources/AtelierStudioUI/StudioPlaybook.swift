#if os(macOS)
    import AtelierCore
    import Foundation

    /// The playbook the studio judges profiles by.
    enum StudioPlaybook {
        /// The shipped playbook from the app bundle's `Playbook` resource folder, else `Playbook.locateShipped()`, with
        /// the owner's override, personal profile and learned targets from the data directory. `nil` when no shipped
        /// playbook is found, and the error when it cannot load; either way profiles then read as none.
        static func load(
            bundle: Bundle = .main, environment: [String: String] = ProcessInfo.processInfo.environment
        ) -> Result<Playbook, PlaybookError>? {
            let bundled = bundle.url(forResource: "Playbook", withExtension: nil)
            guard let shipped = bundled ?? Playbook.locateShipped(environment: environment) else { return nil }
            do throws(PlaybookError) {
                return .success(
                    try Playbook.load(
                        from: shipped, override: Playbook.standardOverride(environment: environment),
                        personalProfile: Playbook.standardPersonalProfile(environment: environment),
                        learnedTargets: Playbook.standardLearnedTargets(environment: environment)))
            } catch {
                return .failure(error)
            }
        }
    }
#endif
