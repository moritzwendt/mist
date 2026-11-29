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

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .installed: return "internaldrive"
        case .steam: return "s.circle"
        case .epic: return "e.circle"
        case .custom: return "folder"
        }
    }

    var isSource: Bool { self == .steam || self == .epic || self == .custom }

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
    case all, installed, available, shared

    var title: String {
        switch self {
        case .all: return "All"
        case .installed: return "Installed"
        case .available: return "Not Installed"
        case .shared: return "Shared"
        }
    }

    func contains(_ game: Game) -> Bool {
        switch self {
        case .all: return true
        case .installed: return game.isInstalled
        case .available: return !game.isInstalled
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

struct GameRoute: Hashable {
    let key: String
    let tab: DetailTab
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
    var includePrimary = true

    var body: some View {
        if includeOpen {
            Button("Open") { commands.open(game, .overview) }
            Divider()
        }
        if game.isInstalled {
            if includePrimary {
                Button(commands.playTitle(for: game)) { commands.play(game) }
            }
            ForEach(Array(commands.alternates(for: game).enumerated()), id: \.offset) { _, alternate in
                Button(alternate.title) { commands.run(alternate, for: game) }
            }
            if includePrimary || !commands.alternates(for: game).isEmpty { Divider() }
            Button("Show in Finder") { commands.reveal(game) }
            Button("Launch Options") { commands.open(game, .options) }
            if game.source == .steam {
                Button("Workshop") { commands.open(game, .workshop) }
            }
            Divider()
            Button(game.removalVerb + "…", role: .destructive) { commands.remove(game) }
        } else if game.source == .custom {
            if includePrimary { Button("Locate…") { commands.locate(game) } }
            Divider()
            Button("Remove…", role: .destructive) { commands.remove(game) }
        } else if includePrimary {
            Button("Install") { commands.install(game) }
        }
    }
}

struct Shell: View {
    let store: MistStore
    @ObservedObject private var library: GameLibrary
    @ObservedObject private var processManager: ProcessManager
    @ObservedObject private var setup: SetupManager
    @ObservedObject private var steamAuth: SteamAuthManager
    @ObservedObject private var downloads: SteamDownloadManager
    @ObservedObject private var gamepad: GamepadNavigator
    @ObservedObject private var updater: UpdateManager
    @Environment(\.openSettings) private var openSettingsWindow
    @AppStorage("settingsTab") private var settingsTab = SettingsTab.accounts.rawValue
    @AppStorage("libraryLayout") private var layout: LibraryLayout = .grid

    @State private var selection: Destination? = .library(.all)
    @State private var path: [GameRoute] = []
    @State private var showSession = false
    @State private var query = ""
    @State private var facet: LibraryFacet = .all
    @State private var pendingRemoval: Game?
    @State private var pendingPick: ExecutablePick?
    @State private var paletteOpen = false
    @State private var webPage: WebPage?
    @State private var finishedGame: Game?
    @State private var focusIndex = 0
    @State private var columns = 1
    @State private var renderer: D3DMetalProvider?
    @State private var onboardingDismissed = UserDefaults.standard.bool(forKey: "onboardingAccountsDismissed")

    init(store: MistStore) {
        self.store = store
        _library = ObservedObject(wrappedValue: store.library)
        _processManager = ObservedObject(wrappedValue: store.processManager)
        _setup = ObservedObject(wrappedValue: store.setup)
        _steamAuth = ObservedObject(wrappedValue: store.steamAuth)
        _downloads = ObservedObject(wrappedValue: store.downloads)
        _gamepad = ObservedObject(wrappedValue: store.gamepad)
        _updater = ObservedObject(wrappedValue: store.updater)
    }

    var body: some View {
        content
            .frame(minWidth: 980, minHeight: 640)
            .background(Theme.canvas)
            .preferredColorScheme(.dark)
            .tint(Theme.signal)
            .overlay { palette }
            .modifier(ShellLifecycle(
                setupComplete: setup.isComplete,
                steamLoggedIn: steamAuth.isLoggedIn,
                epicLoggedIn: processManager.epicLoggedIn,
                scopes: visibleScopes,
                onBoot: boot,
                onSetupComplete: { library.scan() },
                onSteamChange: {
                    refreshOwnedSteamGames()
                    normalizeSelection()
                },
                onAccountsChange: normalizeSelection
            ))
            .modifier(ShellPresentations(
                pendingRemoval: $pendingRemoval,
                pendingPick: $pendingPick,
                webPage: $webPage,
                onRemove: performRemoval,
                onSavePick: savePick
            ))
            .focusedSceneValue(\.mistRescan, { library.scan() })
            .focusedSceneValue(\.mistUpdates, {
                openSettings(tab: .updates)
                Task { await updater.check(userInitiated: true) }
            })
            .focusedSceneValue(\.mistPalette, { withAnimation(.easeOut(duration: 0.16)) { paletteOpen = true } })
            .focusedSceneValue(\.mistAddApp, { presentExecutablePicker(relocatingID: nil) })
    }

    @ViewBuilder private var content: some View {
        if needsOnboarding {
            OnboardingView(setup: setup, steamAuth: steamAuth, processManager: processManager) {
                onboardingDismissed = true
                UserDefaults.standard.set(true, forKey: "onboardingAccountsDismissed")
            }
        } else {
            split
        }
    }

    private var split: some View {
        NavigationSplitView {
            SidebarView(
                selection: $selection,
                scopes: visibleScopes,
                counts: scopeCounts,
                showStore: steamAuth.isLoggedIn,
                showFreeGames: processManager.epicLoggedIn,
                accountName: accountName,
                avatarURL: steamAuth.isLoggedIn ? steamAuth.avatarURL : nil,
                onOpenSettings: { openSettings(tab: .accounts) }
            )
            .navigationSplitViewColumnWidth(min: 210, ideal: 232, max: 280)
        } detail: {
            ZStack {
                NavigationStack(path: $path) {
                    root
                        .navigationDestination(for: GameRoute.self) { route in
                            detail(for: route)
                        }
                }
                if showSession {
                    SessionView(processManager: processManager, rendererLabel: rendererLabel,
                                onMinimize: { withAnimation(.easeOut(duration: 0.2)) { showSession = false } })
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .bottom) {
                ActivityCapsule(
                    downloads: downloads,
                    processManager: processManager,
                    finishedGame: finishedGame,
                    sessionVisible: showSession,
                    onOpenSession: { withAnimation(.easeOut(duration: 0.2)) { showSession = true } },
                    onPlayFinished: {
                        if let game = finishedGame { commands.play(liveGame(game)) }
                        finishedGame = nil
                    },
                    onDismissFinished: { finishedGame = nil }
                )
            }
            .background(Theme.canvas)
        }
        .onChange(of: selection) { _, _ in
            path = []
            query = ""
            facet = .all
            focusIndex = 0
            showSession = false
        }
    }

    @ViewBuilder private var root: some View {
        switch selection ?? .library(.all) {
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
                onOpenSettings: { openSettings(tab: .accounts) },
                onAddApp: { presentExecutablePicker(relocatingID: nil) }
            )
            .id(scope)
        case .store:
            StorePage(ownedAppIDs: Set(library.games.filter { $0.source == .steam }.map(\.id))) { url in
                webPage = WebPage(url: url)
            }
        case .freeGames:
            FreeGamesPage { url in webPage = WebPage(url: url) }
        }
    }

    @ViewBuilder private func detail(for route: GameRoute) -> some View {
        if let game = library.games.first(where: { $0.routeKey == route.key }) {
            GameDetailPage(
                game: game,
                initialTab: route.tab,
                steamAuth: steamAuth,
                steamAppsDir: library.steamAppsDir,
                download: downloadStates[game.id],
                rendererLabel: rendererLabel(game),
                commands: commands,
                onInstallWorkshop: { pubfileID in installWorkshopItem(pubfileID, for: game) },
                onOpenSettings: { openSettings(tab: .accounts) }
            )
            .id(route)
        } else {
            EmptyState(title: "This game is no longer in your library")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.canvas)
        }
    }

    @ViewBuilder private var palette: some View {
        if paletteOpen {
            CommandPalette(
                games: library.games,
                onSelectGame: { game in commands.open(game, .overview) },
                onSelectStore: { appid in
                    if let url = URL(string: "https://store.steampowered.com/app/\(appid)") { webPage = WebPage(url: url) }
                },
                onClose: { withAnimation(.easeOut(duration: 0.14)) { paletteOpen = false } }
            )
            .transition(.opacity)
        }
    }

    private var needsOnboarding: Bool {
        setup.isWorking || !setup.isComplete
            || (!onboardingDismissed && !steamAuth.isLoggedIn && !processManager.epicLoggedIn)
    }

    private var accountName: String? {
        if steamAuth.isLoggedIn {
            return steamAuth.personaName.isEmpty ? steamAuth.accountName : steamAuth.personaName
        }
        return processManager.epicLoggedIn ? processManager.epicUsername : nil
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
        for scope in LibraryScope.allCases { counts[scope] = library.games.filter(scope.contains).count }
        return counts
    }

    private var activeScope: LibraryScope {
        if case .library(let scope) = selection { return scope }
        return .all
    }

    private var scopeGames: [Game] { library.games.filter(activeScope.contains) }

    private var facets: [LibraryFacet] {
        let hasShared = scopeGames.contains(where: \.isFamilyShared)
        return LibraryFacet.allCases.filter { item in
            switch item {
            case .all: return true
            case .installed, .available: return activeScope != .installed
            case .shared: return hasShared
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
        guard gamepad.isConnected, path.isEmpty, games.indices.contains(focusIndex) else { return nil }
        return games[focusIndex].id
    }

    private var downloadStates: [String: DownloadQueueItem] {
        Dictionary(downloads.queue.filter { $0.pubfileID == nil }.map { ($0.appid, $0) },
                   uniquingKeysWith: { first, _ in first })
    }

    private func rendererLabel(_ game: Game) -> String {
        if game.source == .epic { return "Epic runtime" }
        if let renderer { return "D3DMetal · \(renderer.name)" }
        if DXVKManager.isBundled { return "DXVK" }
        return "Basic renderer"
    }

    private var commands: GameCommands {
        GameCommands(
            open: { game, tab in
                showSession = false
                let route = GameRoute(key: game.routeKey, tab: tab)
                if let last = path.last, last.key == route.key {
                    path[path.count - 1] = route
                } else {
                    path.append(route)
                }
            },
            launch: { game, mode in
                withAnimation(.easeOut(duration: 0.2)) { showSession = true }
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

    private func openSettings(tab: SettingsTab) {
        settingsTab = tab.rawValue
        openSettingsWindow()
    }

    private func normalizeSelection() {
        switch selection {
        case .library(let scope):
            if !visibleScopes.contains(scope) { selection = .library(.all) }
        case .store:
            if !steamAuth.isLoggedIn { selection = .library(.all) }
        case .freeGames:
            if !processManager.epicLoggedIn { selection = .library(.all) }
        case nil:
            selection = .library(.all)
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
                withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { finishedGame = game }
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
            path.removeAll { $0.key == game.routeKey }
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
            guard !games.isEmpty, path.isEmpty else { return }
            let step = dx != 0 ? dx : dy * max(1, layout == .list ? 1 : columns)
            focusIndex = max(0, min(games.count - 1, focusIndex + step))
        }
        gamepad.onActivate = {
            let games = visibleGames
            guard path.isEmpty, games.indices.contains(focusIndex) else { return }
            commands.open(games[focusIndex], .overview)
        }
        gamepad.onBack = {
            if showSession {
                showSession = false
            } else if !path.isEmpty {
                path.removeLast()
            }
        }
        gamepad.onCycleSection = { delta in
            let scopes = visibleScopes
            let current = scopes.firstIndex(of: activeScope) ?? 0
            selection = .library(scopes[(current + delta + scopes.count) % scopes.count])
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
    @Binding var webPage: WebPage?
    let onRemove: (Game) -> Void
    let onSavePick: (ExecutablePick, String) -> Void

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
