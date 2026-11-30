import SwiftUI
import AppKit

enum WorkshopID {
    static func parse(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.allSatisfy(\.isNumber) { return trimmed }
        if let components = URLComponents(string: trimmed),
           let value = components.queryItems?.first(where: { $0.name == "id" })?.value,
           !value.isEmpty, value.allSatisfy(\.isNumber) {
            return value
        }
        return nil
    }

    static func pageURL(_ id: String) -> URL? {
        URL(string: "https://steamcommunity.com/sharedfiles/filedetails/?id=\(id)")
    }
}

enum WorkshopSort: CaseIterable, Hashable {
    case trending, popular, topRated, newest

    var browseSort: String {
        switch self {
        case .trending: return "trend"
        case .popular: return "totaluniquesubscribers"
        case .topRated: return "toprated"
        case .newest: return "mostrecent"
        }
    }

    var title: String {
        switch self {
        case .trending: return "Trending"
        case .popular: return "Most subscribed"
        case .topRated: return "Top rated"
        case .newest: return "Newest"
        }
    }
}

@MainActor
final class GameDetailModel: ObservableObject {
    @Published var store: StoreDetails?
    @Published var browse: StoreBrowseInfo?
    @Published var proton: ProtonSummary?
    @Published var players: Int?
    @Published var news: [NewsItem] = []
    @Published var media: [MediaItem] = []
    @Published var aboutBlocks: [RichBlock] = []
    @Published var storeAppID: String?
    @Published var infoLoading = false
    @Published var estimate: PerformanceEstimate?
    @Published var freeBytes: Int64?

    @Published var achievements: [SteamAchievement] = []
    @Published var schema: [AchievementSchemaEntry] = []
    @Published var achievementsLoading = false
    @Published var achievementsError: String?
    @Published var cloudQuota: CloudQuota?
    @Published var cloudFiles: [CloudFile] = []
    @Published var restoring = false
    @Published var cloudMessage: String?
    @Published var cloudError: String?
    @Published var workshopInstalled: [WorkshopItem] = []
    @Published var workshopDetails: [String: WorkshopDetails] = [:]
    @Published var workshopResults: [WorkshopBrowseItem] = []
    @Published var workshopTotal: Int?
    @Published var workshopSort = WorkshopSort.trending
    @Published var workshopLoading = false
    @Published var workshopLoaded = false
    @Published var workshopError: String?
    @Published var workshopHasMore = true
    private var workshopPage = 1
    private var loadedID: String?
    private var d3dMetalAvailable = false

    private struct CachedInfo {
        let store: StoreDetails?
        let browse: StoreBrowseInfo?
        let proton: ProtonSummary?
        let news: [NewsItem]
    }

    private static var cache: [String: CachedInfo] = [:]
    private static var matchedAppIDs: [String: String?] = [:]

    var unlockedCount: Int { achievements.filter { $0.achieved == 1 }.count }
    var achievementTotal: Int { achievements.isEmpty ? (schema.isEmpty ? (store?.achievements?.total ?? 0) : schema.count) : achievements.count }
    var hasPerformanceData: Bool { store?.requirements.isEmpty == false }
    var hasWorkshop: Bool { store == nil || !workshopInstalled.isEmpty || store?.categories.contains { $0.id == 30 } == true }

    func load(game: Game, steamAuth: SteamAuthManager, steamAppsDir: URL, d3dMetalAvailable: Bool) async {
        guard loadedID != game.routeKey else { return }
        loadedID = game.routeKey
        self.d3dMetalAvailable = d3dMetalAvailable
        if !game.isInstalled { freeBytes = InstallLocation.availableBytes(at: InstallLocation.folder(for: game.source)) }

        let appid: String?
        switch game.source {
        case .steam:
            appid = game.id
        case .epic:
            if let known = Self.matchedAppIDs[game.id] {
                appid = known
            } else {
                infoLoading = true
                appid = await GameInfoService.steamAppID(matching: game.name)
                Self.matchedAppIDs[game.id] = appid
            }
        case .custom:
            appid = nil
        }
        storeAppID = appid

        guard let appid else {
            infoLoading = false
            return
        }

        if game.source == .steam {
            workshopInstalled = MistWorkshop.installedItems(appid: game.id, steamAppsDir: steamAppsDir)
            async let info: Void = loadInfo(appid: appid)
            async let achievementsLoad: Void = loadAchievements(appid: appid, steamAuth: steamAuth)
            async let workshop: Void = loadInstalledWorkshop()
            _ = await (info, achievementsLoad, workshop)
            await loadCloud(appid: appid)
        } else {
            await loadInfo(appid: appid)
        }
    }

    private func loadInfo(appid: String) async {
        if let cached = Self.cache[appid] {
            apply(store: cached.store)
            browse = cached.browse
            proton = cached.proton
            news = cached.news
            updateEstimate()
            players = await GameInfoService.currentPlayers(appid: appid)
            return
        }
        infoLoading = true
        async let storeTask = GameInfoService.storeDetails(appid: appid)
        async let browseTask = GameInfoService.browseInfo(appid: appid)
        async let protonTask = GameInfoService.proton(appid: appid)
        async let playersTask = GameInfoService.currentPlayers(appid: appid)
        async let newsTask = GameInfoService.news(appid: appid)
        apply(store: await storeTask)
        infoLoading = false
        browse = await browseTask
        proton = await protonTask
        updateEstimate()
        players = await playersTask
        news = await newsTask
        if store != nil || browse != nil {
            Self.cache[appid] = CachedInfo(store: store, browse: browse, proton: proton, news: news)
        }
    }

    private func apply(store fetched: StoreDetails?) {
        store = fetched
        media = fetched?.media ?? []
        aboutBlocks = fetched?.aboutHTML.map(StoreHTML.blocks) ?? []
        updateEstimate()
    }

    private func updateEstimate() {
        guard let requirements = store?.requirements, !requirements.isEmpty else {
            estimate = nil
            return
        }
        let backend = PerformanceEstimator.backend(directX: requirements.directXVersion, d3dMetalAvailable: d3dMetalAvailable)
        estimate = PerformanceEstimator.estimate(requirements: requirements, hardware: .current, backend: backend, proton: proton)
    }

    private func loadAchievements(appid: String, steamAuth: SteamAuthManager) async {
        achievementsLoading = steamAuth.isLoggedIn
        async let schemaTask = GameInfoService.achievementSchema(appid: appid)
        guard steamAuth.isLoggedIn else {
            schema = await schemaTask
            achievementsLoading = false
            return
        }
        do {
            var list = try await SteamLibraryService.fetchAchievements(appid: appid, steamID: steamAuth.steamID)
            let entries = await schemaTask
            schema = entries
            let byName = Dictionary(entries.map { ($0.apiname, $0) }, uniquingKeysWith: { first, _ in first })
            for index in list.indices {
                guard let entry = byName[list[index].apiname] else { continue }
                list[index].iconURL = entry.icon?.absoluteString
                list[index].iconGrayURL = entry.iconGray?.absoluteString
                list[index].globalPercent = entry.percent
                list[index].hidden = entry.hidden
                if (list[index].name ?? "").isEmpty { list[index].name = entry.name }
                if (list[index].description ?? "").isEmpty { list[index].description = entry.description }
            }
            achievements = list
            let chime = UserDefaults.standard.object(forKey: "achievementChimeEnabled") == nil
                || UserDefaults.standard.bool(forKey: "achievementChimeEnabled")
            if chime && list.contains(where: \.isRecentlyUnlocked) {
                NSSound(named: "Glass")?.play()
            }
        } catch {
            schema = await schemaTask
            achievementsError = (error as? SteamAuthError)?.errorDescription ?? "No achievement data for this game."
        }
        achievementsLoading = false
    }

    private func loadInstalledWorkshop() async {
        guard !workshopInstalled.isEmpty else { return }
        workshopDetails = await GameInfoService.workshopDetails(ids: workshopInstalled.map(\.id))
    }

    private func loadCloud(appid: String) async {
        do {
            cloudQuota = try await RelayManager.cloudQuota(appid: appid)
            cloudFiles = try await RelayManager.cloudFiles(appid: appid).sorted { $0.timeStamp > $1.timeStamp }
        } catch {
            cloudQuota = nil
            cloudFiles = []
        }
    }

    func loadWorkshop(game: Game, search: String, reset: Bool) async {
        guard !workshopLoading else { return }
        workshopLoading = true
        if reset {
            workshopPage = 1
            workshopHasMore = true
        }
        do {
            let fetched = try await WorkshopBrowser.fetch(appid: game.id, sort: workshopSort, search: search, page: workshopPage)
            if reset { workshopResults = fetched.items } else { workshopResults += fetched.items }
            if let total = fetched.total { workshopTotal = total }
            workshopHasMore = !fetched.items.isEmpty && workshopResults.count < (fetched.total ?? Int.max)
            if workshopHasMore { workshopPage += 1 }
            workshopError = nil
        } catch {
            workshopError = (error as? SteamAuthError)?.errorDescription ?? "Couldn't load the Workshop."
        }
        workshopLoading = false
        workshopLoaded = true
    }

    static func cloudDestination(for path: String, game: Game) -> URL? {
        let users = MistEnv.winePrefix.appendingPathComponent("drive_c/users/crossover")
        let placeholders: [String: URL] = [
            "%GameInstall%": URL(fileURLWithPath: game.installDir),
            "%WinAppDataRoaming%": users.appendingPathComponent("AppData/Roaming"),
            "%WinAppDataLocal%": users.appendingPathComponent("AppData/Local"),
            "%WinDocuments%": users.appendingPathComponent("Documents"),
            "%WinSavedGames%": users.appendingPathComponent("Saved Games"),
        ]
        for (placeholder, base) in placeholders where path.hasPrefix(placeholder) {
            return base.appendingPathComponent(String(path.dropFirst(placeholder.count)))
        }
        return URL(fileURLWithPath: game.installDir).appendingPathComponent(path)
    }

    func newestLocalSave(game: Game) -> Date? {
        cloudFiles.compactMap { file -> Date? in
            guard let url = Self.cloudDestination(for: file.path, game: game) else { return nil }
            return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        }.max()
    }

    var newestCloudSave: Date? {
        cloudFiles.map { Date(timeIntervalSince1970: TimeInterval($0.timeStamp)) }.max()
    }

    func restoreCloud(game: Game) {
        restoring = true
        cloudMessage = nil
        cloudError = nil
        let files = cloudFiles
        Task {
            var restored = 0
            for file in files {
                guard let destination = Self.cloudDestination(for: file.path, game: game) else { continue }
                do {
                    try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    _ = try await RelayManager.cloudDownload(appid: game.id, path: file.path, localPath: destination)
                    restored += 1
                } catch {
                    cloudError = "Restored \(restored) of \(files.count). Stopped: \(error.localizedDescription)"
                    restoring = false
                    return
                }
            }
            cloudMessage = "Restored \(restored) file\(restored == 1 ? "" : "s") from Steam Cloud."
            restoring = false
        }
    }
}

struct GameDetailPage: View {
    let game: Game
    @ObservedObject var steamAuth: SteamAuthManager
    let steamAppsDir: URL
    let download: DownloadQueueItem?
    let rendererLabel: String
    let commands: GameCommands
    let onInstallWorkshop: (String) -> Void
    let onOpenSettings: () -> Void
    let onOpenURL: (URL) -> Void
    @Binding var mediaOpen: Bool

    @StateObject private var model = GameDetailModel()
    @State private var tab: DetailTab
    @State private var viewer: Int?

    init(game: Game, initialTab: DetailTab, steamAuth: SteamAuthManager, steamAppsDir: URL,
         download: DownloadQueueItem?, rendererLabel: String, commands: GameCommands,
         onInstallWorkshop: @escaping (String) -> Void, onOpenSettings: @escaping () -> Void,
         onOpenURL: @escaping (URL) -> Void, mediaOpen: Binding<Bool>) {
        self.game = game
        self.steamAuth = steamAuth
        self.steamAppsDir = steamAppsDir
        self.download = download
        self.rendererLabel = rendererLabel
        self.commands = commands
        self.onInstallWorkshop = onInstallWorkshop
        self.onOpenSettings = onOpenSettings
        self.onOpenURL = { url in if url.isWebLink { onOpenURL(url) } }
        _mediaOpen = mediaOpen
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Stage(art: game.heroCandidates, fallbackGame: game, eyebrow: eyebrow, title: game.name, meta: stageMeta, height: 620) {
                    GameStageActions(game: game, download: download, commands: commands)
                }
                VStack(alignment: .leading, spacing: 40) {
                    readouts
                    VStack(alignment: .leading, spacing: 0) {
                        InlineTabs(items: tabs, selection: tabSelection, large: true, title: \.title) { item in
                            item == .achievements && model.achievementTotal > 0 ? model.achievementTotal : nil
                        }
                        Rule(color: Theme.ruleStrong)
                    }
                    tabContent
                }
                .padding(.horizontal, Space.page)
                .padding(.top, 8)
                .padding(.bottom, Space.bottomClearance)
            }
        }
        .background(Theme.black)
        .overlay { MediaViewer(items: model.media, index: $viewer) }
        .animation(.easeOut(duration: 0.15), value: viewer != nil)
        .onChange(of: viewer != nil) { _, open in
            withAnimation(.easeOut(duration: 0.15)) { mediaOpen = open }
        }
        .onDisappear { mediaOpen = false }
        .task(id: game.routeKey) {
            await model.load(game: game, steamAuth: steamAuth, steamAppsDir: steamAppsDir,
                             d3dMetalAvailable: commands.rendererAvailable)
        }
    }

    private var eyebrow: String {
        var parts = [game.sourceLabel]
        if let developer = model.store?.developerName { parts.append(developer) }
        if let year = model.store?.releaseYear { parts.append(year) }
        return parts.joined(separator: "  ·  ")
    }

    private var stageMeta: [String] {
        if let tags = model.browse?.tags, !tags.isEmpty { return Array(tags.prefix(4)) }
        return Array((model.store?.genreNames ?? []).prefix(4))
    }

    private var readouts: some View {
        HStack(alignment: .top, spacing: 24) {
            Readout(label: "Played", value: game.playtimeFormatted ?? "Not yet")
            Readout(label: "Last played", value: game.lastPlayedFormatted ?? "Never")
            sizeReadout
            if game.source == .steam || model.achievementTotal > 0 {
                Readout(label: "Achievements", value: achievementValue, action: game.source == .steam ? { tab = .achievements } : nil)
            }
            if let label = model.browse?.reviewLabel {
                Readout(label: "Reviews", value: label)
            }
            if let estimate = model.estimate {
                Readout(label: "FPS at \(estimate.headlineSetting)", value: estimate.headlineRange) { tab = .performance }
            } else {
                Readout(label: "Runs with", value: rendererLabel)
            }
        }
        .padding(.vertical, 22)
        .overlay(alignment: .bottom) { Rule() }
    }

    @ViewBuilder private var sizeReadout: some View {
        if game.isInstalled {
            Readout(label: "On disk", value: game.hasKnownSize ? game.sizeFormatted : "Installed")
        } else if let needed = model.store?.requirements.storageBytes {
            Readout(label: "Needs", value: Format.bytes(needed), action: model.hasPerformanceData ? { tab = .performance } : nil)
        } else {
            Readout(label: "On disk", value: "Not installed")
        }
    }

    private var achievementValue: String {
        if !model.achievements.isEmpty { return "\(model.unlockedCount) of \(model.achievements.count)" }
        return model.achievementTotal > 0 ? "\(model.achievementTotal)" : "None"
    }

    private var tabs: [DetailTab] {
        var list: [DetailTab] = [.overview]
        if model.hasPerformanceData { list.append(.performance) }
        if game.source == .steam {
            list.append(.achievements)
            if !model.cloudFiles.isEmpty { list.append(.cloud) }
            if model.hasWorkshop { list.append(.workshop) }
        }
        if game.isInstalled { list.append(.options) }
        return list
    }

    private var tabSelection: Binding<DetailTab> {
        Binding(get: { tabs.contains(tab) ? tab : .overview }, set: { tab = $0 })
    }

    @ViewBuilder private var tabContent: some View {
        switch tabSelection.wrappedValue {
        case .overview:
            OverviewTab(game: game, model: model, commands: commands, onOpenURL: onOpenURL) { index in
                viewer = index
            }
        case .performance:
            PerformanceTab(game: game, model: model, d3dMetalAvailable: commands.rendererAvailable)
        case .achievements:
            AchievementsTab(model: model, signedIn: steamAuth.isLoggedIn, onOpenSettings: onOpenSettings)
        case .cloud:
            CloudTab(game: game, model: model)
        case .workshop:
            WorkshopTab(game: game, model: model, onInstall: onInstallWorkshop, onOpenURL: onOpenURL)
        case .options:
            OptionsTab(game: game, commands: commands)
        }
    }
}

enum AchievementFilter: CaseIterable, Hashable {
    case all, unlocked, locked

    var title: String {
        switch self {
        case .all: return "All"
        case .unlocked: return "Unlocked"
        case .locked: return "Locked"
        }
    }
}

enum AchievementSort: CaseIterable, Hashable {
    case unlockedFirst, rarest, common, recent, name

    var title: String {
        switch self {
        case .unlockedFirst: return "Unlocked first"
        case .rarest: return "Rarest"
        case .common: return "Most common"
        case .recent: return "Recently unlocked"
        case .name: return "Name"
        }
    }
}

struct AchievementEntry: Identifiable {
    let id: String
    let name: String
    let description: String
    let icon: URL?
    let iconGray: URL?
    let unlocked: Bool?
    let unlockDate: Date?
    let percent: Double?
    let hidden: Bool
    let recent: Bool

    init(_ achievement: SteamAchievement) {
        id = achievement.apiname
        name = (achievement.name ?? achievement.apiname).trimmingCharacters(in: .whitespacesAndNewlines)
        description = (achievement.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        icon = achievement.iconURL.flatMap(URL.init(string:))
        iconGray = achievement.iconGrayURL.flatMap(URL.init(string:))
        unlocked = achievement.achieved == 1
        unlockDate = achievement.achieved == 1 ? achievement.unlocktime.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil } : nil
        percent = achievement.globalPercent
        hidden = achievement.hidden
        recent = achievement.isRecentlyUnlocked
    }

    init(_ entry: AchievementSchemaEntry) {
        id = entry.apiname
        name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
        description = entry.description.trimmingCharacters(in: .whitespacesAndNewlines)
        icon = entry.icon
        iconGray = entry.iconGray
        unlocked = nil
        unlockDate = nil
        percent = entry.percent
        hidden = entry.hidden
        recent = false
    }

    var rarity: String? {
        guard let percent else { return nil }
        if percent < 5 { return "Ultra rare" }
        if percent < 15 { return "Rare" }
        return nil
    }
}

private struct AchievementsTab: View {
    @ObservedObject var model: GameDetailModel
    let signedIn: Bool
    let onOpenSettings: () -> Void
    @State private var filter = AchievementFilter.all
    @State private var sort = AchievementSort.unlockedFirst

    private var personal: Bool { !model.achievements.isEmpty }

    private var entries: [AchievementEntry] {
        personal ? model.achievements.map(AchievementEntry.init) : model.schema.map(AchievementEntry.init)
    }

    var body: some View {
        if signedIn && model.achievementsLoading {
            HStack(spacing: 10) {
                Spinner()
                Text("Loading achievements").textStyle(.body, Theme.ash)
            }
        } else if entries.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                if let error = model.achievementsError {
                    Text(error).textStyle(.heading, Theme.ash)
                } else {
                    Text("This game has no achievements.").textStyle(.heading, Theme.ash)
                }
                if !signedIn {
                    Button("Open settings", action: onOpenSettings).buttonStyle(.outline)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 40) {
                header
                stats
                VStack(alignment: .leading, spacing: 0) {
                    controls
                    Rule(color: Theme.ruleStrong).padding(.top, 2)
                    LazyVStack(spacing: 0) {
                        ForEach(visible) { entry in
                            AchievementRow(entry: entry)
                        }
                    }
                }
            }
            .frame(maxWidth: 1000, alignment: .leading)
        }
    }

    @ViewBuilder private var header: some View {
        if personal {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(model.unlockedCount)").textStyle(.page)
                    Text("of \(model.achievements.count) unlocked").textStyle(.heading, Theme.ash)
                    Spacer()
                    Text(Format.percent(Double(model.unlockedCount) / Double(max(1, model.achievements.count))))
                        .textStyle(.heading, Theme.ash)
                }
                ProgressLine(value: Double(model.unlockedCount) / Double(max(1, model.achievements.count)), height: 3)
                    .padding(.top, 14)
            }
        } else {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(entries.count)").textStyle(.page)
                    Text("achievements").textStyle(.heading, Theme.ash)
                }
                if !signedIn {
                    HStack(spacing: 14) {
                        Text("Sign in to Steam to track your progress.").textStyle(.body, Theme.ash)
                        Button("Open settings", action: onOpenSettings).buttonStyle(.outline)
                    }
                } else if let error = model.achievementsError {
                    Text(error).textStyle(.body, Theme.ash)
                }
            }
        }
    }

    private var stats: some View {
        let all = entries
        let percents = all.compactMap(\.percent)
        let average = percents.isEmpty ? nil : percents.reduce(0, +) / Double(percents.count)
        let unlocked = all.filter { $0.unlocked == true }
        let locked = all.filter { $0.unlocked != true }
        let rarest = (personal ? unlocked : all).filter { $0.percent != nil }.min { ($0.percent ?? 0) < ($1.percent ?? 0) }
        let easiest = locked.filter { $0.percent != nil }.max { ($0.percent ?? 0) < ($1.percent ?? 0) }
        let latest = unlocked.filter { $0.unlockDate != nil }.max { ($0.unlockDate ?? .distantPast) < ($1.unlockDate ?? .distantPast) }

        return HStack(alignment: .top, spacing: 28) {
            if let average {
                StatBlock(label: "Average completion", value: String(format: "%.0f%%", average))
            }
            if let rarest, let percent = rarest.percent {
                StatBlock(label: personal ? "Rarest unlocked" : "Rarest", value: rarest.name, detail: String(format: "%.1f%% of players", percent))
            }
            if personal, let easiest, let percent = easiest.percent {
                StatBlock(label: "Easiest next", value: easiest.name, detail: String(format: "%.1f%% of players", percent))
            }
            if let latest, let date = latest.unlockDate {
                StatBlock(label: "Last unlocked", value: latest.name, detail: Format.relative(date))
            }
        }
    }

    private var controls: some View {
        HStack(alignment: .firstTextBaseline) {
            if personal {
                InlineTabs(items: AchievementFilter.allCases, selection: $filter, title: \.title) { item in
                    switch item {
                    case .all: return entries.count
                    case .unlocked: return model.unlockedCount
                    case .locked: return entries.count - model.unlockedCount
                    }
                }
            } else {
                Text("Global unlock rates").textStyle(.body, Theme.ash)
            }
            Spacer()
            Menu {
                ForEach(sortOptions, id: \.self) { option in
                    Button(option.title) { sort = option }
                }
            } label: {
                Text("Sort: \(effectiveSort.title)").textStyle(.label, Theme.ash)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .fixedSize()
        }
        .padding(.bottom, 8)
    }

    private var sortOptions: [AchievementSort] {
        personal ? AchievementSort.allCases : [.common, .rarest, .name]
    }

    private var effectiveSort: AchievementSort {
        sortOptions.contains(sort) ? sort : .common
    }

    private var visible: [AchievementEntry] {
        let filtered: [AchievementEntry]
        switch filter {
        case .all: filtered = entries
        case .unlocked: filtered = personal ? entries.filter { $0.unlocked == true } : entries
        case .locked: filtered = personal ? entries.filter { $0.unlocked != true } : entries
        }
        return filtered.sorted { a, b in
            switch effectiveSort {
            case .unlockedFirst:
                if (a.unlocked == true) != (b.unlocked == true) { return a.unlocked == true }
                return (a.percent ?? 101) < (b.percent ?? 101)
            case .rarest:
                return (a.percent ?? 101) < (b.percent ?? 101)
            case .common:
                return (a.percent ?? -1) > (b.percent ?? -1)
            case .recent:
                return (a.unlockDate ?? .distantPast) > (b.unlockDate ?? .distantPast)
            case .name:
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        }
    }
}

struct StatBlock: View {
    let label: String
    let value: String
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).textStyle(.meta, Theme.ash)
            Text(value)
                .textStyle(.heading)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let detail { Text(detail).textStyle(.meta, Theme.ash).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AchievementRow: View {
    let entry: AchievementEntry
    @State private var hovering = false

    private var unlocked: Bool { entry.unlocked ?? true }
    private var concealed: Bool { entry.hidden && entry.unlocked == false && !hovering }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 20) {
                RemoteImage(urls: iconURLs) {
                    ZStack {
                        Theme.ink
                        Image(systemName: unlocked ? "checkmark" : "lock")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.smoke)
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
                .opacity(unlocked ? 1 : 0.55)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(entry.name)
                            .textStyle(.heading, unlocked ? Theme.bone : Theme.ash)
                            .lineLimit(1)
                        if entry.recent { Text("New").textStyle(.label, Theme.bone) }
                        if let rarity = entry.rarity { Text(rarity).textStyle(.label, Theme.ash) }
                    }
                    if concealed {
                        Text("Hidden achievement").textStyle(.meta, Theme.smoke)
                    } else if !entry.description.isEmpty {
                        Text(entry.description).textStyle(.meta, Theme.ash).lineLimit(2)
                    }
                    if let date = entry.unlockDate {
                        Text("Unlocked \(date.formatted(date: .abbreviated, time: .shortened))").textStyle(.meta, Theme.smoke)
                    }
                }
                Spacer(minLength: 20)
                if let percent = entry.percent {
                    VStack(alignment: .trailing, spacing: 7) {
                        Text(String(format: "%.1f%%", percent)).textStyle(.meta, Theme.ash)
                        ProgressLine(value: percent / 100, height: 2, tint: Theme.ash)
                            .frame(width: 72)
                    }
                }
            }
            .padding(.vertical, 14)
            Rule()
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private var iconURLs: [URL] {
        let primary = unlocked ? entry.icon : (entry.iconGray ?? entry.icon)
        return [primary, entry.icon].compactMap { $0 }
    }
}

private struct CloudTab: View {
    let game: Game
    @ObservedObject var model: GameDetailModel
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 0) {
                if let quota = model.cloudQuota {
                    LineRow(title: "Usage", value: "\(Format.bytes(Int64(quota.existingBytes))) of \(Format.bytes(Int64(quota.maxNumBytes)))")
                    LineRow(title: "Files", value: "\(quota.existingFiles)")
                }
                LineRow(title: "Local save", value: model.newestLocalSave(game: game).map(Format.relative) ?? "None found")
                LineRow(title: "Cloud save", value: model.newestCloudSave.map(Format.relative) ?? "None found")
            }
            .frame(maxWidth: 760)
            HStack(spacing: 12) {
                Button("Restore from cloud…") { confirming = true }
                    .buttonStyle(.outline)
                    .disabled(model.cloudFiles.isEmpty || model.restoring)
                if model.restoring { Spinner() }
            }
            if let message = model.cloudMessage {
                Text(message).textStyle(.body)
            } else if let error = model.cloudError {
                Text(error).textStyle(.body, Theme.alert)
            }
        }
        .alert("Restore from cloud?", isPresented: $confirming) {
            Button("Restore", role: .destructive) { model.restoreCloud(game: game) }
            Button("Cancel", role: .cancel) {}
        } message: {
            let count = model.cloudFiles.count
            Text("Your local save\(count == 1 ? " is" : "s are") replaced by the \(count) file\(count == 1 ? "" : "s") stored in Steam Cloud.")
        }
    }
}

private struct WorkshopTab: View {
    let game: Game
    @ObservedObject var model: GameDetailModel
    let onInstall: (String) -> Void
    let onOpenURL: (URL) -> Void

    @State private var idInput = ""
    @State private var search = ""
    @State private var requested: Set<String> = []
    @State private var queuedByID = false

    private var parsedID: String? { WorkshopID.parse(idInput) }

    var body: some View {
        VStack(alignment: .leading, spacing: 48) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Install by link or ID").textStyle(.heading)
                HStack(spacing: 10) {
                    Field(placeholder: "steamcommunity.com/sharedfiles/filedetails/?id=…", text: $idInput, onSubmit: installByID)
                    Button("Install", action: installByID)
                        .buttonStyle(.solid)
                        .disabled(parsedID == nil)
                }
                .frame(maxWidth: 680)
                if !idInput.isEmpty && parsedID == nil {
                    Text("No item ID found in that.").textStyle(.meta, Theme.alert)
                } else if queuedByID {
                    Text("Added to downloads.").textStyle(.meta, Theme.ash)
                }
            }

            if !model.workshopInstalled.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    SectionHead(title: "Downloaded", count: model.workshopInstalled.count)
                    ForEach(model.workshopInstalled) { item in
                        InstalledWorkshopRow(item: item, details: model.workshopDetails[item.id]) {
                            if let url = WorkshopID.pageURL(item.id) { onOpenURL(url) }
                        }
                    }
                }
                .frame(maxWidth: 980)
            }

            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("Browse").textStyle(.heading)
                    if let total = model.workshopTotal, total > 0 {
                        Text(Format.count(total)).textStyle(.meta, Theme.smoke)
                    }
                    Spacer()
                    Field(placeholder: "Search the Workshop", text: $search) {
                        Task { await model.loadWorkshop(game: game, search: search, reset: true) }
                    }
                    .frame(width: 320)
                }
                if search.isEmpty {
                    InlineTabs(items: WorkshopSort.allCases, selection: sortBinding, title: \.title)
                }
                Rule(color: Theme.ruleStrong)
                browseList
            }
            .frame(maxWidth: 980)
        }
        .task {
            if !model.workshopLoaded {
                await model.loadWorkshop(game: game, search: "", reset: true)
            }
        }
    }

    private var sortBinding: Binding<WorkshopSort> {
        Binding(get: { model.workshopSort }, set: { value in
            guard value != model.workshopSort else { return }
            model.workshopSort = value
            Task { await model.loadWorkshop(game: game, search: "", reset: true) }
        })
    }

    @ViewBuilder private var browseList: some View {
        if let error = model.workshopError, model.workshopResults.isEmpty {
            Text(error).textStyle(.body, Theme.ash)
        } else if model.workshopResults.isEmpty && model.workshopLoading {
            Spinner()
        } else if model.workshopResults.isEmpty {
            Text("No Workshop items found.").textStyle(.body, Theme.ash)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.workshopResults) { item in
                    WorkshopRow(item: item, requested: requested.contains(item.id)) {
                        requested.insert(item.id)
                        onInstall(item.id)
                    } onOpen: {
                        if let url = WorkshopID.pageURL(item.id) { onOpenURL(url) }
                    }
                }
                if model.workshopHasMore {
                    Button(model.workshopLoading ? "Loading…" : "Load more") {
                        Task { await model.loadWorkshop(game: game, search: search, reset: false) }
                    }
                    .buttonStyle(.outline)
                    .disabled(model.workshopLoading)
                    .padding(.top, 24)
                }
            }
            .opacity(model.workshopLoading && model.workshopResults.isEmpty == false ? 0.6 : 1)
        }
    }

    private func installByID() {
        guard let id = parsedID else { return }
        onInstall(id)
        idInput = ""
        queuedByID = true
    }
}

private struct InstalledWorkshopRow: View {
    let item: WorkshopItem
    let details: WorkshopDetails?
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 20) {
                Framed {
                    RemoteImage(urls: details?.preview.map { [$0] } ?? []) { Theme.ink }
                }
                .frame(width: 96, height: 54)
                VStack(alignment: .leading, spacing: 4) {
                    Text(details?.title ?? item.id).textStyle(.heading).lineLimit(1)
                    Text(meta).textStyle(.meta, Theme.ash).lineLimit(1)
                }
                Spacer(minLength: 20)
                Button("Open page", action: onOpen).buttonStyle(.textual)
            }
            .padding(.vertical, 12)
            Rule()
        }
    }

    private var meta: String {
        var parts: [String] = []
        if item.sizeBytes > 0 { parts.append(Format.bytes(item.sizeBytes)) }
        if let updated = details?.updated { parts.append("Updated \(Format.relative(updated))") }
        if details?.title != nil { parts.append("ID \(item.id)") }
        return parts.joined(separator: "   ")
    }
}

private struct WorkshopRow: View {
    let item: WorkshopBrowseItem
    let requested: Bool
    let onInstall: () -> Void
    let onOpen: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 20) {
                Button(action: onOpen) {
                    HStack(spacing: 20) {
                        Framed {
                            RemoteImage(urls: item.preview_url.flatMap(URL.init(string:)).map { [$0] } ?? []) { Theme.ink }
                        }
                        .frame(width: 136, height: 77)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.title ?? "Untitled")
                                .textStyle(.heading, hovering ? Color.white : Theme.bone)
                                .lineLimit(1)
                            Text(meta).textStyle(.meta, Theme.ash).lineLimit(1)
                            if let summary = item.short_description.map({ StoreHTML.plain($0) }), !summary.isEmpty {
                                Text(summary).textStyle(.meta, Theme.smoke).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                if let stars = item.stars {
                    HStack(spacing: 2) {
                        ForEach(0..<5, id: \.self) { index in
                            Image(systemName: "star.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(index < stars ? Theme.ash : Theme.rule)
                        }
                    }
                    .help("\(stars) of 5 stars from \(Format.count(item.total_votes ?? 0)) ratings")
                    .accessibilityLabel("\(stars) of 5 stars")
                }
                Button(requested ? "Queued" : "Install", action: onInstall)
                    .buttonStyle(.outline)
                    .disabled(requested)
            }
            .padding(.vertical, 14)
            Rule()
        }
    }

    private var meta: String {
        var parts: [String] = []
        if let subscriptions = item.subscriptions { parts.append("\(Format.compact(subscriptions)) subscribers") }
        if let favorited = item.favorited, favorited > 0 { parts.append("\(Format.compact(favorited)) favorites") }
        if let comments = item.num_comments_public, comments > 0 { parts.append("\(Format.compact(comments)) comments") }
        if let size = item.sizeFormatted { parts.append(size) }
        if let updated = item.updatedDate { parts.append("Updated \(Format.relative(updated))") }
        let tags = item.tagNames.prefix(3)
        if !tags.isEmpty { parts.append(tags.joined(separator: ", ")) }
        return parts.joined(separator: "   ")
    }
}

private struct OptionsTab: View {
    let game: Game
    let commands: GameCommands
    @State private var arguments = ""
    @State private var stored = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 48) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Launch arguments").textStyle(.heading)
                HStack(spacing: 10) {
                    Field(placeholder: "-window -novid", text: $arguments, onSubmit: save)
                    Button(arguments == stored ? "Saved" : "Save", action: save)
                        .buttonStyle(.solid)
                        .disabled(arguments == stored)
                }
                .frame(maxWidth: 680)
            }

            let alternates = commands.alternates(for: game)
            if !alternates.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Other ways to start").textStyle(.heading)
                    HStack(spacing: 10) {
                        ForEach(Array(alternates.enumerated()), id: \.offset) { _, alternate in
                            Button(alternate.title) { commands.run(alternate, for: game) }.buttonStyle(.outline)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                LineRow(title: "Folder", value: game.installDir) {
                    Button("Show in Finder") { commands.reveal(game) }.buttonStyle(.textual)
                }
                if game.hasKnownSize { LineRow(title: "Size", value: game.sizeFormatted) }
            }
            .frame(maxWidth: 900)

            Button(game.source == .custom ? "Remove from Mist…" : "Uninstall…") { commands.remove(game) }
                .buttonStyle(.danger)
        }
        .onAppear {
            stored = GameSettingsStore.customArgs(for: game.id)
            arguments = stored
        }
    }

    private func save() {
        GameSettingsStore.setCustomArgs(arguments, for: game.id)
        stored = arguments
    }
}
