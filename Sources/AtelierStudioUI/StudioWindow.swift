#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// The studio's window, concept A's plan table (decision 249): the house's rooms on the left, the edited plan with a
    /// reference beside it in the middle over a strip of every layout of the room, and the inspector on the right.
    struct StudioWindow: View {
        @Bindable var model: StudioModel
        @Environment(\.undoManager) private var undoManager

        var body: some View {
            // Plain splits rather than `NavigationSplitView`, whose floating sidebar draws in layers a window snapshot
            // cannot capture, so `--screenshot` would show it empty.
            HSplitView {
                Sidebar(model: model)
                    .frame(minWidth: 180, idealWidth: 210, maxWidth: 300)
                center
                    .frame(minWidth: 480, maxWidth: .infinity)
                Inspector(model: model)
                    .frame(minWidth: 260, idealWidth: 300, maxWidth: 400)
            }
            .toolbar { StudioToolbar(model: model) }
            .navigationTitle(title)
            .onChange(of: model.appliedCommits) { registerUndo() }
            .sheet(isPresented: repairPresented) {
                if let proposal = model.repairProposal {
                    RepairSheet(model: model, proposal: proposal)
                }
            }
        }

        private var repairPresented: Binding<Bool> {
            Binding(get: { model.repairProposal != nil }, set: { if !$0 { model.dismissRepair() } })
        }

        /// One registration per applied edit, so the system's undo reaches the layout too; it calls the model, whose
        /// session holds the steps. The Edit menu's items call the model directly (`StudioCommands`).
        private func registerUndo() {
            guard let undoManager, let name = model.session?.undoName else { return }
            undoManager.registerUndo(withTarget: model) { model in
                Task { await model.undo() }
            }
            undoManager.setActionName(name)
        }

        private var title: String {
            model.rooms.first { $0.id == model.selectedRoom }?.name ?? "Drawing Room"
        }

        @ViewBuilder
        private var center: some View {
            if model.selectedRoom != nil {
                VStack(spacing: 0) {
                    CanvasArea(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    LayoutStrip(model: model)
                }
            } else {
                ContentUnavailableView("No Room Selected", systemImage: "square.split.2x2")
            }
        }
    }
#endif
