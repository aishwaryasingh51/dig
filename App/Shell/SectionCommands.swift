import SwiftUI

/// One command a section offers, mirrored from its toolbar into the menu bar.
///
/// Apple: "Make every toolbar item available as a command in the menu bar",
/// because people can hide the toolbar, and keyboard users reach commands
/// through menus. Each section publishes its list with
/// `.focusedSceneValue(\.sectionActions, …)`; `SectionCommands` renders it.
struct SectionAction: Identifiable {
    enum Kind {
        /// ⌘R. Every section's refresh, under its own name.
        case refresh
        /// ⌘⌫, as in Finder. Only ever opens a confirmation, never removes.
        case remove
        case other
    }

    let title: String
    var kind: Kind = .other
    var isEnabled = true
    let perform: () -> Void

    var id: String { title }
}

extension FocusedValues {
    @Entry var sectionActions: [SectionAction]?
}

struct SectionCommands: Commands {
    @FocusedValue(\.sectionActions) private var actions

    var body: some Commands {
        CommandMenu("Actions") {
            let items = actions ?? []
            if items.isEmpty {
                Button("No Actions") { }
                    .disabled(true)
            }
            ForEach(items) { action in
                switch action.kind {
                case .refresh:
                    Button(action.title, action: action.perform)
                        .keyboardShortcut("r", modifiers: .command)
                        .disabled(!action.isEnabled)
                case .remove:
                    Button(action.title, action: action.perform)
                        .keyboardShortcut(.delete, modifiers: .command)
                        .disabled(!action.isEnabled)
                case .other:
                    Button(action.title, action: action.perform)
                        .disabled(!action.isEnabled)
                }
            }
        }
    }
}
