import AtelierStudioModels
import AtelierStudioUI
import SwiftUI

/// Drawing Room: the studio, given the piece extraction that `AtelierStudioModels` connects to the models and the
/// ledger (decision 310).
@main
struct AtelierMacApp: App {
    private let studio = StudioApp(services: StudioServices(pieceExtractor: StudioPieceExtractor(budget: .shared)))

    var body: some Scene { studio.body }
}
