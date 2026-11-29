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
}

enum DownloadText {
    static func status(_ item: DownloadQueueItem) -> String {
        switch item.state {
        case .queued: return "Queued"
        case .paused: return item.progress.map { "Paused at \(Format.percent($0))" } ?? "Paused"
        case .failed(let message): return message
        case .done: return "Done"
        case .downloading:
            var parts: [String] = [item.progress.map(Format.percent) ?? "Starting"]
            if let speed = item.speedFormatted { parts.append(speed) }
            if let eta = item.etaFormatted { parts.append(eta) }
            return parts.joined(separator: " · ")
        }
    }
}

extension DownloadQueueItem {
    var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }
}

@MainActor
final class GameDetailModel: ObservableObject {
    @Published var details: SteamAppDetails?
    @Published var achievements: [SteamAchievement] = []
    @Published var achievementsLoading = false
    @Published var achievementsError: String?
    @Published var cloudQuota: CloudQuota?
    @Published var cloudFiles: [CloudFile] = []
    @Published var restoring = false
    @Published var cloudMessage: String?
    @Published var cloudError: String?
    @Published var workshopInstalled: [WorkshopItem] = []
    @Published var workshopResults: [WorkshopBrowseItem] = []
    @Published var workshopLoading = false
    @Published var workshopLoaded = false
    @Published var workshopError: String?
    @Published var workshopHasMore = true
    private var workshopPage = 1
    private var loadedID: String?

    var unlockedCount: Int { achievements.filter { $0.achieved == 1 }.count }

    func load(game: Game, steamAuth: SteamAuthManager, steamAppsDir: URL) async {
        guard game.source == .steam, loadedID != game.id else { return }
        loadedID = game.id
        workshopInstalled = MistWorkshop.installedItems(appid: game.id, steamAppsDir: steamAppsDir)

        if let fetched = try? await SteamLibraryService.fetchAppDetails(appid: game.id) {
            details = fetched
        }

        guard steamAuth.isLoggedIn else { return }
        achievementsLoading = true
        do {
            var list = try await SteamLibraryService.fetchAchievements(appid: game.id, steamID: steamAuth.steamID)
            let icons = await SteamLibraryService.fetchAchievementIcons(appid: game.id)
            if icons.count == list.count {
                for i in list.indices { list[i].iconURL = icons[i] }
            }
            let percents = await SteamLibraryService.fetchGlobalAchievementPercents(appid: game.id)
            for i in list.indices { list[i].globalPercent = percents[list[i].apiname] }
            list.sort { a, b in
                if a.achieved != b.achieved { return a.achieved > b.achieved }
                return (a.globalPercent ?? 101) < (b.globalPercent ?? 101)
            }
            achievements = list
            let chime = UserDefaults.standard.object(forKey: "achievementChimeEnabled") == nil
                || UserDefaults.standard.bool(forKey: "achievementChimeEnabled")
            if chime && list.contains(where: \.isRecentlyUnlocked) {
                NSSound(named: "Glass")?.play()
            }
        } catch {
            achievementsError = (error as? SteamAuthError)?.errorDescription ?? "No achievement data for this game."
        }
        achievementsLoading = false

        do {
            cloudQuota = try await RelayManager.cloudQuota(appid: game.id)
            cloudFiles = try await RelayManager.cloudFiles(appid: game.id).sorted { $0.timeStamp > $1.timeStamp }
        } catch {
            cloudQuota = nil
            cloudFiles = []
        }
    }

    func loadWorkshop(game: Game, steamAuth: SteamAuthManager, search: String, reset: Bool) async {
        guard !workshopLoading else { return }
        guard steamAuth.isLoggedIn else {
            workshopError = "Sign in to Steam to browse the Workshop."
            workshopLoaded = true
            return
        }
        workshopLoading = true
        if reset {
            workshopPage = 1
            workshopHasMore = true
        }
        do {
            let token = try await steamAuth.mintAccessToken()
            let fetched = try await SteamLibraryService.fetchWorkshopItems(appid: game.id, accessToken: token,
                                                                           page: workshopPage, search: search)
            if reset { workshopResults = fetched } else { workshopResults += fetched }
            workshopHasMore = !fetched.isEmpty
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

    @StateObject private var model = GameDetailModel()
    @State private var tab: DetailTab
    @State private var width: CGFloat = 1100

    private static let heroHeight: CGFloat = 480

    init(game: Game, initialTab: DetailTab, steamAuth: SteamAuthManager, steamAppsDir: URL,
         download: DownloadQueueItem?, rendererLabel: String, commands: GameCommands,
         onInstallWorkshop: @escaping (String) -> Void, onOpenSettings: @escaping () -> Void) {
        self.game = game
        self.steamAuth = steamAuth
        self.steamAppsDir = steamAppsDir
        self.download = download
        self.rendererLabel = rendererLabel
        self.commands = commands
        self.onInstallWorkshop = onInstallWorkshop
        self.onOpenSettings = onOpenSettings
        _tab = State(initialValue: initialTab)
    }

    private var activeDownload: DownloadQueueItem? {
        guard let download, download.state != .done else { return nil }
        return download
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                columns
                    .padding(.horizontal, Space.page)
                    .padding(.top, Space.xxl)
                    .padding(.bottom, Space.capsuleClearance)
            }
            .readWidth(into: $width)
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Theme.canvas)
        .navigationTitle(game.name)
        .task(id: game.id) {
            await model.load(game: game, steamAuth: steamAuth, steamAppsDir: steamAppsDir)
        }
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .frame(height: Self.heroHeight)
                .frame(maxWidth: .infinity)
                .overlay { heroArt }
                .clipped()
                .extendsUnderSidebar()
            LinearGradient(stops: [
                .init(color: .black.opacity(0.55), location: 0),
                .init(color: .black.opacity(0.0), location: 0.28),
                .init(color: .black.opacity(0.25), location: 0.55),
                .init(color: .black, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            heroContent
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.xxl)
        }
        .frame(height: Self.heroHeight)
    }

    @ViewBuilder private var heroArt: some View {
        if game.heroCandidates.isEmpty {
            blurredCover
        } else {
            RemoteImage(urls: game.heroCandidates) { blurredCover }
        }
    }

    private var blurredCover: some View {
        CoverArt(game: game, monogramSize: 80)
            .blur(radius: 60)
            .opacity(0.55)
    }

    private var eyebrow: String {
        var parts = [game.source == .custom ? "My Apps" : game.sourceLabel]
        if let developer = model.details?.developerName { parts.append(developer) }
        if let year = model.details?.releaseYear { parts.append(year) }
        return parts.joined(separator: "  ·  ")
    }

    private var heroContent: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.m) {
                Eyebrow(text: eyebrow, color: Theme.textSecondary)
                Text(game.name)
                    .textStyle(.display)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                    .shadow(color: .black.opacity(0.4), radius: 16, y: 4)
            }
            actions
        }
        .frame(maxWidth: 820, alignment: .leading)
    }

    @ViewBuilder private var actions: some View {
        if let item = activeDownload {
            DownloadStrip(item: item, commands: commands)
                .frame(width: 420)
        } else {
            GlassGroup(spacing: Space.s) {
                HStack(spacing: Space.s) {
                    if game.isInstalled {
                        PrimaryButton(title: commands.playTitle(for: game), symbol: "play.fill", large: true) {
                            commands.play(game)
                        }
                    } else if game.source == .custom {
                        PrimaryButton(title: "Locate…", symbol: "folder", large: true) { commands.locate(game) }
                    } else {
                        PrimaryButton(title: "Install", symbol: "arrow.down", large: true) { commands.install(game) }
                    }
                    if game.isInstalled || game.source == .custom {
                        Menu {
                            GameMenuItems(game: game, commands: commands, includeOpen: false, includePrimary: false)
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 22)
                        }
                        .menuStyle(.button)
                        .menuIndicator(.hidden)
                        .glassButton()
                        .controlSize(.extraLarge)
                        .buttonBorderShape(.roundedRectangle(radius: Radius.control))
                        .fixedSize()
                        .help("More")
                    }
                }
            }
        }
    }

    @ViewBuilder private var columns: some View {
        if width > 1040 {
            HStack(alignment: .top, spacing: Space.section) {
                mainColumn.frame(maxWidth: .infinity, alignment: .leading)
                inspector.frame(width: 288)
            }
        } else {
            VStack(alignment: .leading, spacing: Space.section) {
                mainColumn
                inspector.frame(maxWidth: 560)
            }
        }
    }

    private var tabs: [DetailTab] {
        var list: [DetailTab] = [.overview]
        if game.source == .steam {
            list.append(.achievements)
            if !model.cloudFiles.isEmpty { list.append(.cloud) }
            list.append(.workshop)
        }
        if game.isInstalled { list.append(.options) }
        return list
    }

    private var tabSelection: Binding<DetailTab> {
        Binding(get: { tabs.contains(tab) ? tab : .overview }, set: { tab = $0 })
    }

    private var mainColumn: some View {
        VStack(alignment: .leading, spacing: Space.xxl) {
            if tabs.count > 1 {
                Picker("Section", selection: tabSelection) {
                    ForEach(tabs, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            tabContent
        }
    }

    @ViewBuilder private var tabContent: some View {
        switch tabSelection.wrappedValue {
        case .overview:
            OverviewTab(game: game, details: model.details)
        case .achievements:
            AchievementsTab(model: model, signedIn: steamAuth.isLoggedIn, onOpenSettings: onOpenSettings)
        case .cloud:
            CloudTab(game: game, model: model)
        case .workshop:
            WorkshopTab(game: game, model: model, steamAuth: steamAuth, onInstall: onInstallWorkshop)
        case .options:
            OptionsTab(game: game, commands: commands)
        }
    }

    private var facts: [(String, String, Bool)] {
        var list: [(String, String, Bool)] = []
        if game.isInstalled {
            list.append(("Status", "Installed", false))
        } else {
            list.append(("Status", game.source == .custom ? "File missing" : (game.isFamilyShared ? "Family shared" : "Not installed"), false))
        }
        if game.isInstalled && game.hasKnownSize { list.append(("Size", game.sizeFormatted, true)) }
        if let played = game.playtimeFormatted { list.append(("Played", played, true)) }
        if let last = game.lastPlayedFormatted { list.append(("Last played", last, true)) }
        if !model.achievements.isEmpty {
            list.append(("Achievements", "\(model.unlockedCount) / \(model.achievements.count)", true))
        }
        if let genres = model.details?.genreNames, !genres.isEmpty {
            list.append(("Genres", genres.prefix(3).joined(separator: ", "), false))
        }
        list.append(("Renderer", rendererLabel, false))
        if game.antiCheat != .none { list.append(("Anti-cheat", game.antiCheat.rawValue, false)) }
        return list
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Eyebrow(text: "Details")
            Panel {
                ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                    if index > 0 { Hairline() }
                    FactRow(label: fact.0, value: fact.1, mono: fact.2)
                }
                if game.isInstalled {
                    Hairline()
                    FactRow(label: "Folder", value: URL(fileURLWithPath: game.installDir).lastPathComponent, mono: true) {
                        GlyphButton(symbol: "arrow.up.forward.square", label: "Show in Finder") { commands.reveal(game) }
                    }
                }
            }
        }
    }
}

struct DownloadStrip: View {
    let item: DownloadQueueItem
    let commands: GameCommands

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text(DownloadText.status(item))
                    .textStyle(.data, item.isFailed ? Theme.negative : Theme.text)
                    .lineLimit(1)
                Spacer(minLength: Space.s)
                switch item.state {
                case .downloading:
                    GlyphButton(symbol: "pause.fill", label: "Pause") { commands.pause(item.id) }
                case .paused:
                    GlyphButton(symbol: "play.fill", label: "Resume") { commands.resume(item.id) }
                case .failed:
                    GlyphButton(symbol: "arrow.clockwise", label: "Retry") { commands.retry(item.id) }
                case .queued, .done:
                    EmptyView()
                }
                GlyphButton(symbol: "xmark", label: "Cancel") { commands.cancel(item.id) }
            }
            ProgressBar(value: item.state == .downloading ? item.progress : (item.progress ?? 0), height: 3)
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .glassSurface(in: RoundedRectangle(cornerRadius: Radius.floating, style: .continuous))
    }
}

private struct OverviewTab: View {
    let game: Game
    let details: SteamAppDetails?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xxl) {
            if let summary = details?.short_description, !summary.isEmpty {
                Text(summary)
                    .textStyle(.body, Theme.textSecondary)
                    .lineSpacing(5)
                    .frame(maxWidth: 640, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else if game.source != .steam {
                Text(game.source == .custom ? "An app you added from your Mac." : "No store details for this game.")
                    .textStyle(.body, Theme.textTertiary)
            }
            if let shots = details?.screenshotURLs, !shots.isEmpty {
                VStack(alignment: .leading, spacing: Space.l) {
                    SectionRule(title: "Screenshots", count: min(shots.count, 10))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Space.m) {
                            ForEach(Array(shots.prefix(10)), id: \.self) { shot in
                                Thumbnail(url: URL(string: shot))
                                    .frame(width: 304, height: 171)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct AchievementsTab: View {
    @ObservedObject var model: GameDetailModel
    let signedIn: Bool
    let onOpenSettings: () -> Void

    var body: some View {
        if !signedIn {
            EmptyState(title: "Sign in to Steam to see achievements") {
                SecondaryButton(title: "Open Settings", action: onOpenSettings)
            }
            .frame(maxWidth: 640)
        } else if model.achievementsLoading {
            HStack(spacing: Space.s) {
                Spinner()
                Text("Loading achievements").textStyle(.callout, Theme.textSecondary)
            }
        } else if let error = model.achievementsError, model.achievements.isEmpty {
            Text(error).textStyle(.callout, Theme.textSecondary)
        } else if model.achievements.isEmpty {
            Text("This game has no achievements.").textStyle(.callout, Theme.textSecondary)
        } else {
            VStack(alignment: .leading, spacing: Space.xl) {
                summary
                LazyVStack(spacing: 0) {
                    ForEach(model.achievements) { achievement in
                        AchievementRow(achievement: achievement)
                        Hairline()
                    }
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
        }
    }

    private var summary: some View {
        let total = max(1, model.achievements.count)
        let fraction = Double(model.unlockedCount) / Double(total)
        return VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text("\(model.unlockedCount)").textStyle(.title)
                Text("of \(model.achievements.count) unlocked").textStyle(.callout, Theme.textSecondary)
                Spacer()
                Text(Format.percent(fraction)).textStyle(.data, Theme.textSecondary)
            }
            ProgressBar(value: fraction, height: 3)
        }
    }
}

private struct AchievementRow: View {
    let achievement: SteamAchievement

    private var isUnlocked: Bool { achievement.achieved == 1 }

    var body: some View {
        HStack(spacing: Space.l) {
            RemoteImage(urls: achievement.iconURL.flatMap(URL.init(string:)).map { [$0] } ?? []) {
                ZStack {
                    Theme.raised
                    Image(systemName: isUnlocked ? "checkmark" : "lock")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
            .saturation(isUnlocked ? 1 : 0)
            .opacity(isUnlocked ? 1 : 0.45)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: Space.s) {
                    Text(achievement.name ?? achievement.apiname)
                        .textStyle(.headline, isUnlocked ? Theme.text : Theme.textSecondary)
                        .lineLimit(1)
                    if achievement.isRecentlyUnlocked { Tag(text: "New", color: Theme.signal) }
                    if let rarity = achievement.rarityLabel { Tag(text: rarity) }
                }
                if let description = achievement.description, !description.isEmpty {
                    Text(description)
                        .textStyle(.callout, Theme.textTertiary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: Space.l)
            if let percent = achievement.globalPercent {
                Text(String(format: "%.1f%%", percent)).textStyle(.data, Theme.textTertiary)
            }
        }
        .padding(.vertical, Space.m)
    }
}

private struct CloudTab: View {
    let game: Game
    @ObservedObject var model: GameDetailModel
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            Panel {
                if let quota = model.cloudQuota {
                    FactRow(label: "Usage",
                            value: "\(Format.bytes(Int64(quota.existingBytes))) of \(Format.bytes(Int64(quota.maxNumBytes)))")
                    Hairline()
                    FactRow(label: "Files", value: "\(quota.existingFiles)")
                    Hairline()
                }
                FactRow(label: "Local save", value: model.newestLocalSave(game: game).map(Format.relative) ?? "None found")
                Hairline()
                FactRow(label: "Cloud save", value: model.newestCloudSave.map(Format.relative) ?? "None found")
            }
            .frame(maxWidth: 560)
            HStack(spacing: Space.m) {
                SecondaryButton(title: "Restore from Cloud…", symbol: "icloud.and.arrow.down") { confirming = true }
                    .disabled(model.cloudFiles.isEmpty || model.restoring)
                if model.restoring { Spinner() }
            }
            if let message = model.cloudMessage {
                Text(message).textStyle(.callout, Theme.positive)
            } else if let error = model.cloudError {
                Text(error).textStyle(.callout, Theme.negative)
            }
        }
        .alert("Restore from Cloud?", isPresented: $confirming) {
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
    @ObservedObject var steamAuth: SteamAuthManager
    let onInstall: (String) -> Void

    @State private var idInput = ""
    @State private var search = ""
    @State private var requested: Set<String> = []
    @State private var queuedByID = false

    private var parsedID: String? { WorkshopID.parse(idInput) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.section) {
            VStack(alignment: .leading, spacing: Space.l) {
                SectionRule(title: "Install by ID")
                HStack(spacing: Space.s) {
                    TextField("Workshop link or item ID", text: $idInput)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.large)
                        .onSubmit(installByID)
                    SecondaryButton(title: "Install", action: installByID)
                        .disabled(parsedID == nil)
                }
                .frame(maxWidth: 560)
                if !idInput.isEmpty && parsedID == nil {
                    Text("No item ID found in that.").textStyle(.callout, Theme.negative)
                } else if queuedByID {
                    Text("Added to downloads.").textStyle(.callout, Theme.positive)
                }
            }

            if !model.workshopInstalled.isEmpty {
                VStack(alignment: .leading, spacing: Space.l) {
                    SectionRule(title: "Downloaded", count: model.workshopInstalled.count)
                    Panel {
                        ForEach(Array(model.workshopInstalled.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { Hairline() }
                            FactRow(label: item.id, value: item.sizeBytes > 0 ? Format.bytes(item.sizeBytes) : "")
                        }
                    }
                    .frame(maxWidth: 560)
                }
            }

            VStack(alignment: .leading, spacing: Space.l) {
                SectionRule(title: "Browse")
                TextField("Search the Workshop", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .frame(maxWidth: 360)
                    .onSubmit {
                        Task { await model.loadWorkshop(game: game, steamAuth: steamAuth, search: search, reset: true) }
                    }
                browseList
            }
        }
        .frame(maxWidth: 760, alignment: .leading)
        .task {
            if !model.workshopLoaded {
                await model.loadWorkshop(game: game, steamAuth: steamAuth, search: "", reset: true)
            }
        }
    }

    @ViewBuilder private var browseList: some View {
        if let error = model.workshopError, model.workshopResults.isEmpty {
            Text(error).textStyle(.callout, Theme.textSecondary)
        } else if model.workshopResults.isEmpty && model.workshopLoading {
            Spinner()
        } else if model.workshopResults.isEmpty {
            Text("No Workshop items found.").textStyle(.callout, Theme.textSecondary)
        } else {
            VStack(alignment: .leading, spacing: Space.l) {
                LazyVStack(spacing: 0) {
                    ForEach(model.workshopResults) { item in
                        WorkshopRow(item: item, requested: requested.contains(item.id)) {
                            requested.insert(item.id)
                            onInstall(item.id)
                        }
                        Hairline()
                    }
                }
                if model.workshopHasMore {
                    SecondaryButton(title: model.workshopLoading ? "Loading…" : "Load More") {
                        Task { await model.loadWorkshop(game: game, steamAuth: steamAuth, search: search, reset: false) }
                    }
                    .disabled(model.workshopLoading)
                }
            }
        }
    }

    private func installByID() {
        guard let id = parsedID else { return }
        onInstall(id)
        idInput = ""
        queuedByID = true
    }
}

private struct WorkshopRow: View {
    let item: WorkshopBrowseItem
    let requested: Bool
    let onInstall: () -> Void

    var body: some View {
        HStack(spacing: Space.l) {
            Thumbnail(url: item.preview_url.flatMap(URL.init(string:)))
                .frame(width: 112, height: 63)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title ?? "Untitled").textStyle(.headline).lineLimit(1)
                if let summary = item.short_description, !summary.isEmpty {
                    Text(summary).textStyle(.callout, Theme.textTertiary).lineLimit(1)
                }
                Text(meta).textStyle(.data, Theme.textTertiary)
            }
            Spacer(minLength: Space.l)
            SecondaryButton(title: requested ? "Queued" : "Install", action: onInstall)
                .disabled(requested)
        }
        .padding(.vertical, Space.m)
    }

    private var meta: String {
        var parts: [String] = []
        if let subscriptions = item.subscriptions { parts.append("\(Format.compact(subscriptions)) subscribers") }
        if let size = item.sizeFormatted { parts.append(size) }
        return parts.joined(separator: " · ")
    }
}

private struct OptionsTab: View {
    let game: Game
    let commands: GameCommands
    @State private var arguments = ""
    @State private var stored = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.section) {
            VStack(alignment: .leading, spacing: Space.l) {
                SectionRule(title: "Launch arguments")
                HStack(spacing: Space.s) {
                    TextField("-window -novid", text: $arguments)
                        .textFieldStyle(.roundedBorder)
                        .font(TextStyle.data.font)
                        .controlSize(.large)
                        .onSubmit(save)
                    SecondaryButton(title: arguments == stored ? "Saved" : "Save", action: save)
                        .disabled(arguments == stored)
                }
                .frame(maxWidth: 560)
            }

            let alternates = commands.alternates(for: game)
            if !alternates.isEmpty {
                VStack(alignment: .leading, spacing: Space.l) {
                    SectionRule(title: "Launch modes")
                    HStack(spacing: Space.s) {
                        ForEach(Array(alternates.enumerated()), id: \.offset) { _, alternate in
                            SecondaryButton(title: alternate.title, symbol: alternate.icon) { commands.run(alternate, for: game) }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: Space.l) {
                SectionRule(title: "Files")
                Panel {
                    FactRow(label: "Location", value: game.installDir) {
                        GlyphButton(symbol: "arrow.up.forward.square", label: "Show in Finder") { commands.reveal(game) }
                    }
                    if game.hasKnownSize {
                        Hairline()
                        FactRow(label: "Size", value: game.sizeFormatted)
                    }
                }
                .frame(maxWidth: 560)
            }

            SecondaryButton(title: game.source == .custom ? "Remove from Mist…" : "Uninstall…", symbol: "trash", role: .destructive) {
                commands.remove(game)
            }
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
