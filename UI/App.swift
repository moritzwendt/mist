import SwiftUI

@main
struct MistApp: App {
    @FocusedValue(\.mistRescan) private var rescan
    @FocusedValue(\.mistSettings) private var settings
    @FocusedValue(\.mistUpdates) private var updates
    @FocusedValue(\.mistPalette) private var palette
    @FocusedValue(\.mistAddApp) private var addApp

    var body: some Scene {
        WindowGroup {
            Shell()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add App…") { addApp?() }
                    .keyboardShortcut("n", modifiers: .command)
                    .disabled(addApp == nil)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { settings?() }
                    .keyboardShortcut(",", modifiers: .command)
                    .disabled(settings == nil)
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updates?() }
                    .disabled(updates == nil)
            }
            CommandMenu("Library") {
                Button("Search…") { palette?() }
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
    }
}
