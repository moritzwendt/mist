import SwiftUI

@MainActor
final class MistStore: ObservableObject {
    let library: GameLibrary
    let processManager: ProcessManager
    let setup: SetupManager
    let steamAuth: SteamAuthManager
    let downloads: SteamDownloadManager
    let gamepad: GamepadNavigator
    let updater: UpdateManager

    init() {
        let library = GameLibrary()
        self.library = library
        processManager = ProcessManager(library: library)
        setup = SetupManager()
        steamAuth = SteamAuthManager()
        downloads = SteamDownloadManager(steamAppsDir: library.steamAppsDir)
        gamepad = GamepadNavigator()
        updater = UpdateManager()
    }
}

private struct RescanKey: FocusedValueKey { typealias Value = () -> Void }
private struct UpdatesKey: FocusedValueKey { typealias Value = () -> Void }
private struct PaletteKey: FocusedValueKey { typealias Value = () -> Void }
private struct AddAppKey: FocusedValueKey { typealias Value = () -> Void }
private struct SettingsKey: FocusedValueKey { typealias Value = () -> Void }

extension FocusedValues {
    var mistRescan: (() -> Void)? {
        get { self[RescanKey.self] }
        set { self[RescanKey.self] = newValue }
    }
    var mistUpdates: (() -> Void)? {
        get { self[UpdatesKey.self] }
        set { self[UpdatesKey.self] = newValue }
    }
    var mistPalette: (() -> Void)? {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
    var mistAddApp: (() -> Void)? {
        get { self[AddAppKey.self] }
        set { self[AddAppKey.self] = newValue }
    }
    var mistSettings: (() -> Void)? {
        get { self[SettingsKey.self] }
        set { self[SettingsKey.self] = newValue }
    }
}
