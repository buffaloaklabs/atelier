#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// The Edit menu's Undo and Redo, named for the active layout's steps ("Undo Move armchair-1"), in place of the
    /// standard items; and the Item menu's edits of the selection.
    struct StudioCommands: Commands {
        let launch: StudioLaunch

        var body: some Commands {
            CommandGroup(replacing: .undoRedo) {
                Button(undoTitle) {
                    guard let model = launch.model else { return }
                    Task { await model.undo() }
                }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(launch.model?.session?.canUndo != true)
                Button(redoTitle) {
                    guard let model = launch.model else { return }
                    Task { await model.redo() }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(launch.model?.session?.canRedo != true)
            }
        }

        private var undoTitle: String {
            launch.model?.session?.undoName.map { "Undo \($0)" } ?? "Undo"
        }

        private var redoTitle: String {
            launch.model?.session?.redoName.map { "Redo \($0)" } ?? "Redo"
        }
    }
#endif
