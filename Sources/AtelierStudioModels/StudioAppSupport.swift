#if os(macOS)
    import AtelierDevModels
    import AtelierObjectCapture
    import AtelierStudio
    import AtelierStudioUI
    import Foundation

    /// The app's `StudioServices` in one call, so its one source stays small (decision 376).
    public enum StudioAppSupport {
        /// The piece extraction, the designer and the critic over the one launch budget, the budget's tally, and the
        /// child processes ended on quit.
        public static func services() -> StudioServices {
            StudioServices(
                pieceExtractor: StudioPieceExtractor(budget: .shared), designer: StudioDesigner(),
                critic: StudioCritic(), calls: StudioCallBudget.shared, endChildProcesses: endChildProcesses,
                killChildProcesses: { ProcessGroups.killEveryGroup() },
                captureProcessor: PhotogrammetryCaptureProcessor())
        }

        /// Ends every CLI of every scope and waits until none is left: SIGTERM, up to 2 s, then SIGKILL. The quit path
        /// calls it after waiting for the run's calls, which end their own CLIs first.
        public static let endChildProcesses: @Sendable () async -> Void = {
            await ProcessGroups.terminateEveryGroup(grace: .seconds(2))
        }
    }
#endif
