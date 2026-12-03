#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The edited plan, and the reference plan beside it when one is chosen. Both are the same room drawn with the same
    /// options in panes of the same size, so they share a scale.
    struct CanvasArea: View {
        @Bindable var model: StudioModel

        var body: some View {
            HStack(spacing: 0) {
                if let active = model.activeVariant {
                    PlanPane(
                        title: active, caption: model.referenceVariant == nil ? nil : "Editing",
                        scene: model.planScene(for: active))
                }
                if let reference = model.referenceVariant {
                    Divider()
                    PlanPane(title: reference, caption: "Reference", scene: model.planScene(for: reference))
                }
            }
        }
    }

    /// One plan with its title bar.
    struct PlanPane: View {
        let title: String
        let caption: String?
        let scene: PlanScene?

        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    if let caption {
                        Text(caption.uppercased())
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Text(title).font(.callout.weight(.medium))
                    Spacer()
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(.bar)
                Divider()
                if let scene {
                    PlanCanvas(scene: scene)
                } else {
                    Color(nsColor: .textBackgroundColor)
                }
            }
        }
    }
#endif
