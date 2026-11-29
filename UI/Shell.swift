import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum LibraryScope: String, CaseIterable, Hashable {
    case all, installed, steam, epic, custom

    var title: String {
        switch self {
        case .all: return "All Games"
        case .installed: return "Installed"
        case .steam: return "Steam"
        case .epic: return "Epic"
        case .custom: return "My Apps"
        }
    }

    func contains(_ game: Game) -> Bool {
        switch self {
        case .all: return true
        case .installed: return game.isInstalled
        case .steam: return game.source == .steam
        case .epic: return game.source == .epic
        case .custom: return game.source == .custom
        }
    }
}

enum LibraryFacet: String, CaseIterable, Hashable {
    case all, installed, available, owned, shared

    var title: String {
        switch self {
        case .all: return "All"
        case .installed: return "Installed"
        case .available: return "Not installed"
        case .owned: return "Owned"
        case .shared: return "Shared"
        }
    }

    func contains(_ game: Game) -> Bool {
        switch self {
        case .all: return true
        case .installed: return game.isInstalled
        case .available: return !game.isInstalled
        case .owned: return !game.isFamilyShared
        case .shared: return game.isFamilyShared
        }
    }
}

enum LibraryLayout: String {
    case grid, list
}

enum LibraryOrder {
    static func sorted(_ games: [Game]) -> [Game] {
        games.sorted { a, b in
            if a.isInstalled != b.isInstalled { return a.isInstalled }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }
}

enum Destination: Hashable {
    case library(LibraryScope)
    case store
    case freeGames
    case downloads
    case settings
}

enum DetailTab: String, CaseIterable, Hashable {
    case overview, achievements, cloud, workshop, options

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .achievements: return "Achievements"
        case .cloud: return "Cloud Saves"
        case .workshop: return "Workshop"
        case .options: return "Options"
        }
    }
}

struct DetailRoute: Equatable {
    var game: Game
    var tab: DetailTab
}

struct ExecutablePick: Identifiable {
    let id = UUID()
    let path: String
    let suggestedName: String
    let relocatingID: String?
}

struct WebPage: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct GameCommands {
    var open: (Game, DetailTab) -> Void
    var launch: (Game, ProcessManager.LaunchMode) -> Void
    var install: (Game) -> Void
    var remove: (Game) -> Void
    var reveal: (Game) -> Void
    var locate: (Game) -> Void
    var pause: (String) -> Void
    var resume: (String) -> Void
    var cancel: (String) -> Void
    var retry: (String) -> Void
    var rendererAvailable: Bool

    func bundle(for game: Game) -> GameActions.Bundle {
        GameActions.Bundle(
            onLaunch: { launch(game, .normal) },
            onLaunchNoEAC: { launch(game, .noEAC) },
            onLaunchGPTK: { launch(game, .gptk) }
        )
    }

    func play(_ game: Game) {
        GameActions.bestPlay(for: game, d3dMetalAvailable: rendererAvailable)(bundle(for: game))
    }

    func alternates(for game: Game) -> [GameActions.Alternate] {
        GameActions.alternates(for: game, d3dMetalAvailable: rendererAvailable)
    }

    func run(_ alternate: GameActions.Alternate, for game: Game) {
        alternate.run(bundle(for: game))
    }

    func playTitle(for game: Game) -> String {
        game.antiCheat != .none ? "Play Offline" : "Play"
    }
}

struct GameMenuItems: View {
    let game: Game
    let commands: GameCommands
    var includeOpen = true

    var body: some View {
        if includeOpen {
            Button("Open") { commands.open(game, .overview) }
            Divider()
        }
        if game.isInstalled {
            Button(commands.playTitle(for: game)) { commands.play(game) }
            ForEach(Array(commands.alternates(for: game).enumerated()), id: \.offset) { _, alternate in
                Button(alternate.title) { commands.run(alternate, for: game) }
            }
            Divider()
            Button("Show in Finder") { commands.reveal(game) }
            Button("Launch Options") { commands.open(game, .options) }
            if game.source == .steam {
                Button("Workshop") { commands.open(game, .workshop) }
            }
            Divider()
            Button(game.removalVerb + "…", role: .destructive) { commands.remove(game) }
        } else if game.source == .custom {
            Button("Locate…") { commands.locate(game) }
            Divider()
            Button("Remove…", role: .destructive) { commands.remove(game) }
        } else {
            Button("Install") { commands.install(game) }
        }
    }
}

struct DownloadSummary: Equatable {
    var count: Int
    var progress: Double?
    var active: Bool
}

struct Shell: View {
    @StateObject private var library: GameLibrary
    @StateObject private var processManager: ProcessManager
    @StateObject private var setup = SetupManager()
    @StateObject private var steamAuth = SteamAuthManager()
    @StateObject private var downloads: SteamDownloadManager
    @StateObject private var gamepad = GamepadNavigator()
    @StateObject private var updater = UpdateManager()

    @State private var destination: Destination = .library(.all)
    @State private var route: DetailRoute?
    @State private var showSession = false
    @State private var query = ""
    @State private var facet: LibraryFacet = .all
    @AppStorage("libraryLayout") private var layout: LibraryLayout = .grid
    @State private var pendingRemoval: Game?
    @State private var pendingPick: ExecutablePick?
    @State private var paletteOpen = false
    @State private var webPage: WebPage?
    @State private var toastGame: Game?
    @State private var focusIndex = 0
    @State private var columns = 1
    @State private var renderer: D3DMetalProvider?
    @State private var onboardingDismissed = UserDefaults.standard.bool(forKey: "onboardingAccountsDismissed")

    init() {
        let lib = GameLibrary()
        _library = StateObject(wrappedValue: lib)
        _processManager = StateObject(wrappedValue: ProcessManager(library: lib))
        _downloads = StateObject(wrappedValue: SteamDownloadManager(steamAppsDir: lib.steamAppsDir))
    }

    var body: some View {
        root
            .frame(minWidth: 920, minHeight: 600)
            .background(Theme.canvas)
            .preferredColorScheme(.dark)
            .modifier(ShellLifecycle(
                setupComplete: setup.isComplete,
                steamLoggedIn: steamAuth.isLoggedIn,
                epicLoggedIn: processManager.epicLoggedIn,
                scopes: visibleScopes,
                onBoot: boot,
                onSetupComplete: { library.scan() },
                onSteamChange: {
                    refreshOwnedSteamGames()
                    normalizeDestination()
                },
                onAccountsChange: normalizeDestination
            ))
            .modifier(ShellPresentations(
                pendingRemoval: $pendingRemoval,
                pendingPick: $pendingPick,
                paletteOpen: $paletteOpen,
                webPage: $webPage,
                games: library.games,
                onRemove: performRemoval,
                onSavePick: savePick,
                onPaletteGame: { game in commands.open(game, .overview) },
                onPaletteStore: { appid in
                    if let url = URL(string: "https://store.steampowered.com/app/\(appid)") { webPage = WebPage(url: url) }
                }
            ))
            .overlay(alignment: .bottomTrailing) { toast }
            .focusedSceneValue(\.mistRescan, { library.scan() })
            .focusedSceneValue(\.mistSettings, { navigate(.settings) })
            .focusedSceneValue(\.mistUpdates, {
                navigate(.settings)
                Task { await updater.check(userInitiated: true) }
            })
            .focusedSceneValue(\.mistPalette, { paletteOpen = true })
            .focusedSceneValue(\.mistAddApp, { presentExecutablePicker(relocatingID: nil) })
    }

    @ViewBuilder private var root: some View {
        if needsOnboarding {
            OnboardingView(setup: setup, steamAuth: steamAuth, processManager: processManager) {
                onboardingDismissed = true
                UserDefaults.standard.set(true, forKey: "onboardingAccountsDismissed")
            }
        } else {
            HStack(spacing: 0) {
                Sidebar(
                    destination: destination,
                    scopes: visibleScopes,
                    counts: scopeCounts,
                    showStore: steamAuth.isLoggedIn,
                    showFreeGames: processManager.epicLoggedIn,
                    downloads: downloadSummary,
                    showDownloads: downloadSummary != nil || destination == .downloads,
                    accountName: accountName,
                    avatarURL: steamAuth.isLoggedIn ? steamAuth.avatarURL : nil,
                    focusedScope: nil,
                    onSelect: navigate
                )
                Hairline(vertical: true)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.canvas)
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder private var content: some View {
        if showSession {
            SessionView(processManager: processManager, rendererLabel: rendererLabel) {
                showSession = false
            }
        } else if let route {
            GameDetailPage(
                game: liveGame(route.game),
                tab: Binding(get: { self.route?.tab ?? .overview }, set: { self.route?.tab = $0 }),
                steamAuth: steamAuth,
                steamAppsDir: library.steamAppsDir,
                download: downloadStates[route.game.id],
                rendererLabel: rendererLabel,
                commands: commands,
                onBack: { self.route = nil },
                onInstallWorkshop: { pubfileID in installWorkshopItem(pubfileID, for: route.game) },
                onOpenSettings: { navigate(.settings) }
            )
            .id(route.game.id + route.game.source.rawValue)
        } else {
            switch destination {
            case .library(let scope):
                LibraryPage(
                    scope: scope,
                    games: visibleGames,
                    scopeTotal: scopeGames.count,
                    facet: $facet,
                    facets: facets,
                    query: $query,
                    layout: $layout,
                    needsSignIn: scopeNeedsSignIn,
                    downloadStates: downloadStates,
                    focusedID: focusedGameID,
                    commands: commands,
                    onColumnsChange: { columns = $0 },
                    onOpenSettings: { navigate(.settings) },
                    onAddApp: { presentExecutablePicker(relocatingID: nil) }
                )
                .id(scope)
            case .store:
                StorePage(ownedAppIDs: Set(library.games.filter { $0.source == .steam }.map(\.id))) { url in
                    webPage = WebPage(url: url)
                }
            case .freeGames:
                FreeGamesPage { url in webPage = WebPage(url: url) }
            case .downloads:
                DownloadsPage(downloads: downloads, processManager: processManager)
            case .settings:
                SettingsPage(
                    steamAuth: steamAuth,
                    processManager: processManager,
                    updater: updater,
                    library: library,
                    onRescan: { library.scan() },
                    onOpenProfile: openSteamProfile
                )
            }
        }
    }

    @ViewBuilder private var toast: some View {
        if let game = toastGame {
            InstallToast(game: game, onPlay: {
                commands.play(liveGame(game))
                toastGame = nil
            }, onDismiss: { toastGame = nil })
            .padding(20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: game.id) {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                if toastGame?.id == game.id { withAnimation(.easeOut(duration: 0.2)) { toastGame = nil } }
            }
        }
    }

    private var needsOnboarding: Bool {
        setup.isWorking || !setup.isComplete
            || (!onboardingDismissed && !steamAuth.isLoggedIn && !processManager.epicLoggedIn)
    }

    private var accountName: String? {
        guard steamAuth.isLoggedIn else {
            return processManager.epicLoggedIn ? processManager.epicUsername : nil
        }
        return steamAuth.personaName.isEmpty ? steamAuth.accountName : steamAuth.personaName
    }

    private var visibleScopes: [LibraryScope] {
        var scopes: [LibraryScope] = [.all, .installed]
        if steamAuth.isLoggedIn { scopes.append(.steam) }
        if processManager.epicLoggedIn { scopes.append(.epic) }
        if library.games.contains(where: { $0.source == .custom }) { scopes.append(.custom) }
        return scopes
    }

    private var scopeCounts: [LibraryScope: Int] {
        var counts: [LibraryScope: Int] = [:]
        for scope in LibraryScope.allCases {
            counts[scope] = library.games.filter(scope.contains).count
        }
        return counts
    }

    private var activeScope: LibraryScope {
        if case .library(let scope) = destination { return scope }
        return .all
    }

    private var scopeGames: [Game] {
        library.games.filter(activeScope.contains)
    }

    private var facets: [LibraryFacet] {
        let hasShared = scopeGames.contains(where: \.isFamilyShared)
        return LibraryFacet.allCases.filter { item in
            switch item {
            case .all: return true
            case .installed, .available: return activeScope != .installed
            case .owned, .shared: return hasShared
            }
        }
    }

    private var visibleGames: [Game] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let active = facets.contains(facet) ? facet : .all
        return LibraryOrder.sorted(scopeGames.filter { game in
            active.contains(game) && (needle.isEmpty || game.name.localizedCaseInsensitiveContains(needle))
        })
    }

    private var scopeNeedsSignIn: Bool {
        switch activeScope {
        case .steam: return !steamAuth.isLoggedIn
        case .epic: return !processManager.epicLoggedIn
        case .custom: return false
        case .all, .installed: return !steamAuth.isLoggedIn && !processManager.epicLoggedIn
        }
    }

    private var focusedGameID: String? {
        let games = visibleGames
        guard gamepad.isConnected, games.indices.contains(focusIndex) else { return nil }
        return games[focusIndex].id
    }

    private var downloadStates: [String: DownloadQueueItem] {
        Dictionary(downloads.queue.filter { $0.pubfileID == nil }.map { ($0.appid, $0) },
                   uniquingKeysWith: { first, _ in first })
    }

    private var downloadSummary: DownloadSummary? {
        let count = downloads.queue.count + (processManager.epicInstalling ? 1 : 0)
        guard count > 0 else { return nil }
        let active = downloads.queue.first(where: { $0.state == .downloading })
        return DownloadSummary(count: count, progress: active?.progress,
                               active: active != nil || processManager.epicInstalling)
    }

    private var rendererLabel: (Game) -> String {
        let provider = renderer
        return { game in
            if game.source == .epic { return "Epic runtime" }
            if let provider { return "D3DMetal via \(provider.name)" }
            if DXVKManager.isBundled { return "DXVK" }
            return "Basic renderer"
        }
    }

    private var commands: GameCommands {
        GameCommands(
            open: { game, tab in
                showSession = false
                route = DetailRoute(game: game, tab: tab)
            },
            launch: { game, mode in
                showSession = true
                processManager.launchGame(game, mode: mode)
            },
            install: install,
            remove: { pendingRemoval = $0 },
            reveal: { game in
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: game.installDir)])
            },
            locate: { game in presentExecutablePicker(relocatingID: game.id) },
            pause: { downloads.pause(id: $0) },
            resume: { downloads.resume(id: $0) },
            cancel: { downloads.cancel(id: $0) },
            retry: { downloads.retry(id: $0) },
            rendererAvailable: renderer != nil
        )
    }

    private func liveGame(_ game: Game) -> Game {
        library.games.first(where: { $0 == game }) ?? game
    }

    private func navigate(_ target: Destination) {
        route = nil
        showSession = false
        if target != destination {
            query = ""
            facet = .all
            focusIndex = 0
        }
        destination = target
    }

    private func normalizeDestination() {
        switch destination {
        case .library(let scope):
            if !visibleScopes.contains(scope) { destination = .library(.all) }
        case .store:
            if !steamAuth.isLoggedIn { destination = .library(.all) }
        case .freeGames:
            if !processManager.epicLoggedIn { destination = .library(.all) }
        case .downloads, .settings:
            break
        }
    }

    private func boot() {
        renderer = D3DMetalProvider.detect()
        setup.refresh()
        library.scan()
        processManager.checkEpicLogin()
        refreshOwnedSteamGames()
        configureGamepad()
        updater.checkOnLaunchIfEnabled()
    }

    private func install(_ game: Game) {
        switch game.source {
        case .epic:
            processManager.epicInstall(appName: game.id)
        case .steam:
            downloads.enqueue(appid: game.id, name: game.name, steamAccountName: steamAuth.accountName,
                              coverURL: URL(string: SteamLibraryService.coverURL(forAppID: game.id))) {
                library.scan()
                withAnimation(.easeOut(duration: 0.2)) { toastGame = game }
            }
        case .custom:
            break
        }
    }

    private func installWorkshopItem(_ pubfileID: String, for game: Game) {
        downloads.enqueueWorkshopItem(appid: game.id, pubfileID: pubfileID, gameName: game.name,
                                      steamAccountName: steamAuth.accountName) {
            library.scan()
        }
    }

    private func performRemoval(_ game: Game) {
        switch game.source {
        case .steam: library.uninstallSteamGame(game)
        case .epic: processManager.epicUninstall(appName: game.id)
        case .custom:
            library.removeCustomApp(id: game.id)
            if route?.game == game { route = nil }
        }
    }

    private func savePick(_ pick: ExecutablePick, name: String) {
        if let id = pick.relocatingID {
            library.relocateCustomApp(id: id, newExePath: pick.path)
        } else {
            library.addCustomApp(name: name, exePath: pick.path)
        }
    }

    private func presentExecutablePicker(relocatingID: String?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "exe") ?? .item]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            pendingPick = ExecutablePick(path: url.path,
                                         suggestedName: url.deletingPathExtension().lastPathComponent,
                                         relocatingID: relocatingID)
        }
    }

    private func openSteamProfile() {
        guard !steamAuth.steamID.isEmpty,
              let url = URL(string: "https://steamcommunity.com/profiles/\(steamAuth.steamID)") else { return }
        webPage = WebPage(url: url)
    }

    private func refreshOwnedSteamGames() {
        guard steamAuth.isLoggedIn else { return }
        Task {
            do {
                let owned: [OwnedGame]
                if let relayOwned = try? await RelayManager.ownedLibrary(), !relayOwned.isEmpty {
                    owned = relayOwned.map {
                        OwnedGame(id: $0.id, name: $0.name, playtimeForever: $0.playtimeForever,
                                  coverURL: SteamLibraryService.coverURL(forAppID: $0.id),
                                  lastPlayed: $0.lastPlayed)
                    }
                } else {
                    let token = try await steamAuth.mintAccessToken()
                    owned = try await SteamLibraryService.fetchOwnedGames(accessToken: token, steamID: steamAuth.steamID)
                }
                await MainActor.run {
                    library.applyOwnedSteamGames(owned)
                    library.lastError = nil
                }
            } catch {
                await MainActor.run {
                    if let authError = error as? SteamAuthError,
                       authError.message.localizedCaseInsensitiveContains("expired")
                        || authError.message.localizedCaseInsensitiveContains("log in again") {
                        library.lastError = "Your Steam session expired. Sign in again."
                        steamAuth.logOut()
                    } else {
                        library.lastError = "Couldn't load your Steam library: \(error.localizedDescription)"
                    }
                }
            }
            if let shared = try? await RelayManager.familyLibrary() {
                await MainActor.run { library.applyFamilyLibraryGames(shared) }
            }
            if let persona = try? await RelayManager.persona() {
                await MainActor.run {
                    steamAuth.personaName = persona.personaName
                    steamAuth.avatarURL = persona.avatarURL
                }
            }
        }
    }

    private func configureGamepad() {
        gamepad.onMove = { dx, dy in
            let games = visibleGames
            guard !games.isEmpty, route == nil else { return }
            let step = dx != 0 ? dx : dy * max(1, layout == .list ? 1 : columns)
            focusIndex = max(0, min(games.count - 1, focusIndex + step))
        }
        gamepad.onActivate = {
            let games = visibleGames
            guard route == nil, games.indices.contains(focusIndex) else { return }
            commands.open(games[focusIndex], .overview)
        }
        gamepad.onBack = {
            if route != nil { route = nil } else if showSession { showSession = false }
        }
        gamepad.onCycleSection = { delta in
            let scopes = visibleScopes
            let current = scopes.firstIndex(of: activeScope) ?? 0
            let next = (current + delta + scopes.count) % scopes.count
            navigate(.library(scopes[next]))
        }
    }
}

private struct ShellLifecycle: ViewModifier {
    let setupComplete: Bool
    let steamLoggedIn: Bool
    let epicLoggedIn: Bool
    let scopes: [LibraryScope]
    let onBoot: () -> Void
    let onSetupComplete: () -> Void
    let onSteamChange: () -> Void
    let onAccountsChange: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear(perform: onBoot)
            .onChange(of: setupComplete) { _, complete in if complete { onSetupComplete() } }
            .onChange(of: steamLoggedIn) { _, _ in onSteamChange() }
            .onChange(of: epicLoggedIn) { _, _ in onAccountsChange() }
            .onChange(of: scopes) { _, _ in onAccountsChange() }
    }
}

private struct ShellPresentations: ViewModifier {
    @Binding var pendingRemoval: Game?
    @Binding var pendingPick: ExecutablePick?
    @Binding var paletteOpen: Bool
    @Binding var webPage: WebPage?
    let games: [Game]
    let onRemove: (Game) -> Void
    let onSavePick: (ExecutablePick, String) -> Void
    let onPaletteGame: (Game) -> Void
    let onPaletteStore: (String) -> Void

    func body(content: Content) -> some View {
        content
            .alert(removalTitle, isPresented: removalBinding, presenting: pendingRemoval) { game in
                Button(game.removalVerb, role: .destructive) {
                    onRemove(game)
                    pendingRemoval = nil
                }
                Button("Cancel", role: .cancel) { pendingRemoval = nil }
            } message: { game in
                Text(game.source == .custom
                     ? "Mist forgets this app. The file on disk stays untouched."
                     : "The installed files are deleted from disk. You can install the game again later.")
            }
            .sheet(item: $pendingPick) { pick in
                NameAppSheet(pick: pick) { name in
                    onSavePick(pick, name)
                    pendingPick = nil
                } onCancel: {
                    pendingPick = nil
                }
            }
            .sheet(isPresented: $paletteOpen) {
                CommandPalette(games: games, onSelectGame: onPaletteGame, onSelectStore: onPaletteStore)
            }
            .sheet(item: $webPage) { page in
                WebSheet(url: page.url)
            }
    }

    private var removalTitle: String {
        guard let game = pendingRemoval else { return "" }
        return "\(game.removalVerb) \(game.name)?"
    }

    private var removalBinding: Binding<Bool> {
        Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } })
    }
}

private struct RescanKey: FocusedValueKey { typealias Value = () -> Void }
private struct SettingsKey: FocusedValueKey { typealias Value = () -> Void }
private struct UpdatesKey: FocusedValueKey { typealias Value = () -> Void }
private struct PaletteKey: FocusedValueKey { typealias Value = () -> Void }
private struct AddAppKey: FocusedValueKey { typealias Value = () -> Void }

extension FocusedValues {
    var mistRescan: (() -> Void)? {
        get { self[RescanKey.self] }
        set { self[RescanKey.self] = newValue }
    }
    var mistSettings: (() -> Void)? {
        get { self[SettingsKey.self] }
        set { self[SettingsKey.self] = newValue }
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
}
