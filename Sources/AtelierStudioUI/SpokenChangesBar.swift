#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// Under the plans while changes asked for in the headset are not kept (decision 2113): how many, Keep and Discard.
    struct SpokenChangesBar: View {
        let model: StudioModel
        @Environment(\.studioColors) private var colors

        var body: some View {
            let count = model.unkeptChanges.count
            if count > 0 {
                Rectangle().fill(colors.border).frame(height: 1)
                HStack(spacing: 8) {
                    Label(SpokenChangesBar.words(count), systemImage: "visionpro")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Discard") { Task { await model.discardChanges() } }
                        .help("Put the pieces back as the layout has them")
                    Button("Keep") { Task { await model.keepChanges() } }
                        .buttonStyle(.borderedProminent)
                        .help("Add the products to your pieces and put them in the layout")
                }
                .disabled(model.spoken.isKeeping)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }

        static func words(_ count: Int) -> String {
            count == 1
                ? "1 change from the Vision Pro is not kept" : "\(count) changes from the Vision Pro are not kept"
        }
    }
#endif
