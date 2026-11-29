import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum LibraryScope: String, CaseIterable, Hashable {
    case all, installed, steam, epic, custom

    var title: String {
        switch self {
        case .all: return "Library"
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
    case all, installed, available, shared

    var title: String {
        switch self {
        case .all: return "All"
        case .installed: return "Installed"
        case .available: return "Not installed"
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
    case settings

    var title: String {
        switch self {
        case .library(let scope): return scope.title
        case .store: return "Store"
        case .freeGames: return "Free Games"
        case .settings: return "Settings"
        }
    }
}

enum DetailTab: String, CaseIterable, Hashable {
    case overview, performance, achievements, cloud, workshop, options

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .performance: return "Performance"
        case .achievements: return "Achievements"
        case .cloud: return "Cloud saves"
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

struct PendingSwitch {
    let game: Game
    let mode: ProcessManager.LaunchMode
    let runningName: String
}

struct WebPage: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct DownloadSummary: Equatable {
    var title: String
    var progress: Double?
    var count: Int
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
        game.antiCheat != .none ? "Play offline" : "Play"
    }
}

struct GameMenuItems: View {
    let game: Game
    let commands: GameCommands
    var includeOpen = true
    var includePrimary = true

    var body: some View {
        if includeOpen {
            Button("Details") { commands.open(game, .overview) }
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
            Button("Launch options") { commands.open(game, .options) }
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
    @ObservedObject private var downloads: DownloadManager
    @ObservedObject private var gamepad: GamepadNavigator
    @ObservedObject private var updater: UpdateManager

    @State private var destination: Destination = .library(.all)
    @State private var path: [GameRoute] = []
    @State private var showSession = false
    @State private var query = ""
    @State private var storeQuery = ""
    @State private var facet: LibraryFacet = .all
    @State private var featuredKey: String?
    @State private var pendingRemoval: Game?
    @State private var pendingInstall: Game?
    @State private var pendingSwitch: PendingSwitch?
    @State private var pendingPick: ExecutablePick?
    @State private var paletteOpen = false
    @State private var mediaOpen = false
    @State private var webPage: WebPage?
    @State private var finishedGame: Game?
    @State private var focusIndex = 0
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
            .frame(minWidth: 1000, minHeight: 680)
            .background(Theme.black)
            .ignoresSafeArea()
            .preferredColorScheme(.dark)
            .tint(Theme.bone)
            .overlay { palette }
            .modifier(ShellLifecycle(
                setupComplete: setup.isComplete,
                steamLoggedIn: steamAuth.isLoggedIn,
                epicLoggedIn: processManager.epicLoggedIn,
                destinations: navDestinations,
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
                pendingInstall: $pendingInstall,
                pendingSwitch: $pendingSwitch,
                pendingPick: $pendingPick,
                webPage: $webPage,
                onRemove: performRemoval,
                onInstall: startInstall,
                onSwitch: performSwitch,
                onSavePick: savePick
            ))
            .onChange(of: processManager.phase) { _, phase in handlePhase(phase) }
            .focusedSceneValue(\.mistRescan, { library.scan() })
            .focusedSceneValue(\.mistSettings, { navigate(.settings) })
            .focusedSceneValue(\.mistUpdates, {
                navigate(.settings)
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
            main
        }
    }

    private var main: some View {
        ZStack(alignment: .top) {
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if showSession {
                SessionView(processManager: processManager, rendererLabel: rendererLabel) {
                    withAnimation(.easeOut(duration: 0.2)) { showSession = false }
                }
                .transition(.opacity)
            }
            if !mediaOpen {
                TopBar(
                    destinations: navDestinations,
                    selected: path.isEmpty ? destination : nil,
                    canGoBack: !path.isEmpty || showSession,
                    query: searchBinding,
                    searchPrompt: destination == .store ? "Search Steam" : "Search library",
                    showsSearch: showsSearch,
                    downloads: downloads,
                    processManager: processManager,
                    accountName: accountName,
                    avatarURL: steamAuth.isLoggedIn ? steamAuth.avatarURL : nil,
                    accountSelected: destination == .settings && path.isEmpty,
                    onSelect: navigate,
                    onBack: goBack,
                    onAccount: { navigate(.settings) }
                )
                .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            ActivityCapsule(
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
    }

    @ViewBuilder private var page: some View {
        if let route = path.last {
            detail(for: route)
                .id(route)
                .transition(.opacity)
        } else {
            switch destination {
            case .library(let scope):
                LibraryPage(
                    scope: scope,
                    games: scopeGames(scope),
                    query: query,
                    facet: $facet,
                    featuredKey: $featuredKey,
                    needsSignIn: needsSignIn(scope),
                    downloadStates: downloadStates,
                    focusedID: focusedGameID,
                    commands: commands,
                    onOpenSettings: { navigate(.settings) },
                    onAddApp: { presentExecutablePicker(relocatingID: nil) }
                )
                .id(scope)
            case .store:
                StorePage(query: storeQuery, ownedAppIDs: Set(library.games.filter { $0.source == .steam }.map(\.id))) { url in
                    webPage = WebPage(url: url)
                }
            case .freeGames:
                FreeGamesPage { url in webPage = WebPage(url: url) }
            case .settings:
                SettingsPage(steamAuth: steamAuth, processManager: processManager, updater: updater, library: library,
                             onOpenProfile: openSteamProfile)
            }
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
                onOpenSettings: { navigate(.settings) },
                onOpenURL: { url in webPage = WebPage(url: url) },
                mediaOpen: $mediaOpen
            )
        } else {
            EmptyMessage(title: "This game is gone", message: "It's no longer in your library.")
                .padding(.horizontal, Space.page)
                .padding(.top, 120)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

    private var searchBinding: Binding<String> {
        destination == .store ? $storeQuery : $query
    }

    private var showsSearch: Bool {
        guard path.isEmpty, !showSession else { return false }
        switch destination {
        case .library, .store: return true
        case .freeGames, .settings: return false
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

    private var navDestinations: [Destination] {
        var list: [Destination] = [.library(.all), .library(.installed)]
        if steamAuth.isLoggedIn { list.append(.library(.steam)) }
        if processManager.epicLoggedIn { list.append(.library(.epic)) }
        if library.games.contains(where: { $0.source == .custom }) { list.append(.library(.custom)) }
        if steamAuth.isLoggedIn { list.append(.store) }
        if processManager.epicLoggedIn { list.append(.freeGames) }
        return list
    }

    private func scopeGames(_ scope: LibraryScope) -> [Game] {
        LibraryOrder.sorted(library.games.filter(scope.contains))
    }

    private func needsSignIn(_ scope: LibraryScope) -> Bool {
        switch scope {
        case .steam: return !steamAuth.isLoggedIn
        case .epic: return !processManager.epicLoggedIn
        case .custom: return false
        case .all, .installed: return !steamAuth.isLoggedIn && !processManager.epicLoggedIn
        }
    }

    private var visibleLibraryGames: [Game] {
        guard case .library(let scope) = destination else { return [] }
        let needle = query.trimmingCharacters(in: .whitespaces)
        return scopeGames(scope).filter { game in
            facet.contains(game) && (needle.isEmpty || game.name.localizedCaseInsensitiveContains(needle))
        }
    }

    private var focusedGameID: String? {
        let games = visibleLibraryGames
        guard gamepad.isConnected, path.isEmpty, games.indices.contains(focusIndex) else { return nil }
        return games[focusIndex].id
    }

    private var downloadStates: [String: DownloadQueueItem] {
        Dictionary(downloads.queue.filter { $0.pubfileID == nil }.map { ($0.appid, $0) },
                   uniquingKeysWith: { first, _ in first })
    }

    private func rendererLabel(_ game: Game) -> String {
        if game.source == .epic { return "Epic runtime" }
        if let renderer { return "D3DMetal via \(renderer.name)" }
        if DXVKManager.isBundled { return "DXVK" }
        return "Basic renderer"
    }

    private var commands: GameCommands {
        GameCommands(
            open: { game, tab in
                showSession = false
                let route = GameRoute(key: game.routeKey, tab: tab)
                withAnimation(.easeOut(duration: 0.2)) {
                    if let last = path.last, last.key == route.key {
                        path[path.count - 1] = route
                    } else {
                        path.append(route)
                    }
                }
            },
            launch: { game, mode in
                if processManager.isActive, let running = processManager.currentGame {
                    if running == game {
                        withAnimation(.easeOut(duration: 0.25)) { showSession = true }
                    } else {
                        pendingSwitch = PendingSwitch(game: game, mode: mode, runningName: running.name)
                    }
                    return
                }
                withAnimation(.easeOut(duration: 0.25)) { showSession = true }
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
        withAnimation(.easeOut(duration: 0.2)) {
            showSession = false
            path = []
            if target != destination {
                query = ""
                facet = .all
                featuredKey = nil
                focusIndex = 0
            }
            destination = target
        }
    }

    private func goBack() {
        withAnimation(.easeOut(duration: 0.2)) {
            if showSession {
                showSession = false
            } else if !path.isEmpty {
                path.removeLast()
            }
        }
    }

    private func normalizeDestination() {
        if destination != .settings && !navDestinations.contains(destination) {
            destination = .library(.all)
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
        downloads.onFinished = handleFinishedDownload
        downloads.resumeAfterLaunch()
    }

    private func install(_ game: Game) {
        guard game.source != .custom else { return }
        pendingInstall = game
    }

    private func startInstall(_ game: Game, folder: URL, size: InstallSize?) {
        downloads.enqueue(game: game, folder: folder, size: size)
    }

    private func handleFinishedDownload(_ item: DownloadQueueItem, finalize: @escaping () -> Void) {
        library.scan {
            finalize()
            guard item.pubfileID == nil,
                  let game = library.games.first(where: { $0.id == item.appid && $0.source == item.source }) else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { finishedGame = game }
        }
    }

    private func installWorkshopItem(_ pubfileID: String, for game: Game) {
        downloads.enqueueWorkshopItem(appid: game.id, pubfileID: pubfileID, gameName: game.name)
    }

    private func performSwitch(_ pending: PendingSwitch) {
        withAnimation(.easeOut(duration: 0.25)) { showSession = true }
        processManager.switchGame(to: pending.game, mode: pending.mode)
    }

    private func handlePhase(_ phase: ProcessManager.LaunchPhase) {
        switch phase {
        case .idle:
            withAnimation(.easeOut(duration: 0.2)) { showSession = false }
        case .failed:
            withAnimation(.easeOut(duration: 0.2)) { showSession = true }
        case .preparing, .running, .ended:
            break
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
            let games = visibleLibraryGames
            guard !games.isEmpty, path.isEmpty else { return }
            let step = dx != 0 ? dx : dy
            focusIndex = max(0, min(games.count - 1, focusIndex + step))
            featuredKey = games[focusIndex].routeKey
        }
        gamepad.onActivate = {
            let games = visibleLibraryGames
            guard path.isEmpty, games.indices.contains(focusIndex) else { return }
            commands.open(games[focusIndex], .overview)
        }
        gamepad.onBack = goBack
        gamepad.onCycleSection = { delta in
            let list = navDestinations
            let current = list.firstIndex(of: destination) ?? 0
            navigate(list[(current + delta + list.count) % list.count])
        }
    }
}

struct TopBar: View {
    let destinations: [Destination]
    let selected: Destination?
    let canGoBack: Bool
    @Binding var query: String
    let searchPrompt: String
    let showsSearch: Bool
    @ObservedObject var downloads: DownloadManager
    @ObservedObject var processManager: ProcessManager
    let accountName: String?
    let avatarURL: URL?
    let accountSelected: Bool
    let onSelect: (Destination) -> Void
    let onBack: () -> Void
    let onAccount: () -> Void

    @State private var showQueue = false

    private var summary: DownloadSummary? {
        let count = downloads.queue.count
        guard count > 0 else { return nil }
        if let active = downloads.queue.first(where: { $0.state == .downloading }) {
            return DownloadSummary(title: active.name, progress: active.progress, count: count)
        }
        return DownloadSummary(title: downloads.queue.first?.name ?? "Downloads", progress: downloads.queue.first?.progress, count: count)
    }

    var body: some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: 70, height: 1)
            if canGoBack {
                chip {
                    Button(action: onBack) {
                        Label("Back", systemImage: "chevron.left")
                            .labelStyle(BackLabelStyle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                }
            }
            GlassGroup(spacing: 4) {
                HStack(spacing: 2) {
                    ForEach(destinations, id: \.self) { item in
                        NavItem(title: item.title, selected: item == selected) { onSelect(item) }
                    }
                }
                .padding(2)
                .glassSurface(in: RoundedRectangle(cornerRadius: Radius.floating, style: .continuous))
            }
            Spacer(minLength: 12)
            if showsSearch {
                SearchChip(query: $query, prompt: searchPrompt)
            }
            if let summary {
                chip {
                    Button { showQueue.toggle() } label: {
                        HStack(spacing: 8) {
                            ProgressRing(value: summary.progress)
                            Text(summary.progress.map { "\(summary.title)  \(Format.percent($0))" } ?? summary.title)
                                .font(Typo.font(12, .medium))
                                .foregroundStyle(Theme.bone)
                                .lineLimit(1)
                            if summary.count > 1 {
                                Text("+\(summary.count - 1)").textStyle(.meta, Theme.ash)
                            }
                        }
                        .frame(maxWidth: 240)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showQueue, arrowEdge: .bottom) {
                        DownloadsPanel(downloads: downloads)
                    }
                }
            }
            chip(highlighted: accountSelected) {
                Button(action: onAccount) {
                    HStack(spacing: 8) {
                        if let accountName {
                            AccountAvatar(url: avatarURL, name: accountName, size: 18)
                            Text(accountName)
                                .font(Typo.font(12, .medium))
                                .lineLimit(1)
                        } else {
                            Text("Sign in").font(Typo.font(12, .medium))
                        }
                    }
                    .foregroundStyle(accountSelected ? Theme.black : Theme.bone)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Settings")
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .frame(height: 32)
        .frame(maxWidth: .infinity)
        .background(WindowDragArea())
    }

    private func chip<Content: View>(highlighted: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(highlighted ? Theme.bone : .clear, in: RoundedRectangle(cornerRadius: Radius.floating, style: .continuous))
            .glassSurface(in: RoundedRectangle(cornerRadius: Radius.floating, style: .continuous), interactive: true)
    }
}

private struct BackLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 10, weight: .bold))
            configuration.title.font(Typo.font(12, .medium))
        }
        .foregroundStyle(Theme.bone)
    }
}

private struct NavItem: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typo.font(12.5, .medium))
                .tracking(-0.1)
                .foregroundStyle(selected ? Theme.black : (hovering ? Theme.bone : Theme.ash))
                .padding(.horizontal, 11)
                .frame(height: 22)
                .background(RoundedRectangle(cornerRadius: Radius.control + 1, style: .continuous).fill(selected ? Theme.bone : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct SearchChip: View {
    @Binding var query: String
    let prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.ash)
            TextField("", text: $query, prompt: Text(prompt).foregroundColor(Theme.ash))
                .textFieldStyle(.plain)
                .font(Typo.font(12, .medium))
                .foregroundStyle(Theme.bone)
                .focused($focused)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.ash)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(width: focused || !query.isEmpty ? 240 : 170, height: 26)
        .glassSurface(in: RoundedRectangle(cornerRadius: Radius.floating, style: .continuous), interactive: true)
        .animation(.easeOut(duration: 0.15), value: focused)
    }
}

private struct ShellLifecycle: ViewModifier {
    let setupComplete: Bool
    let steamLoggedIn: Bool
    let epicLoggedIn: Bool
    let destinations: [Destination]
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
            .onChange(of: destinations) { _, _ in onAccountsChange() }
    }
}

private struct ShellPresentations: ViewModifier {
    @Binding var pendingRemoval: Game?
    @Binding var pendingInstall: Game?
    @Binding var pendingSwitch: PendingSwitch?
    @Binding var pendingPick: ExecutablePick?
    @Binding var webPage: WebPage?
    let onRemove: (Game) -> Void
    let onInstall: (Game, URL, InstallSize?) -> Void
    let onSwitch: (PendingSwitch) -> Void
    let onSavePick: (ExecutablePick, String) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(item: $pendingInstall) { game in
                InstallSheet(game: game) { folder, size in
                    pendingInstall = nil
                    onInstall(game, folder, size)
                } onCancel: {
                    pendingInstall = nil
                }
            }
            .alert(switchTitle, isPresented: switchBinding, presenting: pendingSwitch) { pending in
                Button("Stop and play", role: .destructive) {
                    pendingSwitch = nil
                    onSwitch(pending)
                }
                Button("Cancel", role: .cancel) { pendingSwitch = nil }
            } message: { _ in
                Text("Unsaved progress will be lost.")
            }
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

    private var switchTitle: String {
        guard let pending = pendingSwitch else { return "" }
        return "Stop \(pending.runningName) and play \(pending.game.name)?"
    }

    private var switchBinding: Binding<Bool> {
        Binding(get: { pendingSwitch != nil }, set: { if !$0 { pendingSwitch = nil } })
    }

    private var removalBinding: Binding<Bool> {
        Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } })
    }
}
