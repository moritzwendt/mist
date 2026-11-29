import SwiftUI

@main
struct MistApp: App {
    @StateObject private var store = MistStore()
    @FocusedValue(\.mistRescan) private var rescan
    @FocusedValue(\.mistUpdates) private var updates
    @FocusedValue(\.mistPalette) private var palette
    @FocusedValue(\.mistAddApp) private var addApp

    var body: some Scene {
        WindowGroup {
            Shell(store: store)
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1240, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add App…") { addApp?() }
                    .keyboardShortcut("n", modifiers: .command)
                    .disabled(addApp == nil)
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updates?() }
                    .disabled(updates == nil)
            }
            CommandMenu("Library") {
                Button("Quick Search…") { palette?() }
                    .keyboardShortcut("k", modifiers: .command)
                    .disabled(palette == nil)
                Divider()
                Button("Rescan Games") { rescan?() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(rescan == nil)
            }
            CommandGroup(replacing: .help) {
                Link("Mist on GitHub", destination: URL(string: "https://github.com/98przem/mist")!)
            }
        }

        Settings {
            SettingsWindow(store: store)
        }
    }
}
