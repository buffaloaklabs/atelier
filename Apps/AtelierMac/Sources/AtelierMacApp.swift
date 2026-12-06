import AtelierStudioModels
import AtelierStudioUI
import SwiftUI

/// Drawing Room: the studio, given the services `AtelierStudioModels` connects to the models and the ledger (decisions
/// 310 and 376), with the application delegate that asks before quitting during a run.
@main
struct AtelierMacApp: App {
    @NSApplicationDelegateAdaptor(StudioAppDelegate.self) private var delegate
    private let studio = StudioApp(services: StudioAppSupport.services())

    var body: some Scene { studio.body }
}
