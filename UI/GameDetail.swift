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

@MainActor
final class GameDetailModel: ObservableObject {
    @Published var details: SteamAppDetails?
    @Published var achievements: [SteamAchievement] = []
    @Published var achievementsLoading = false
    @Published var achievementsError: String?
    @Published var cloudQuota: CloudQuota?
    @Published var cloudFiles: [CloudFile] = []
    @Published var cloudLoading = false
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

        cloudLoading = true
        do {
            cloudQuota = try await RelayManager.cloudQuota(appid: game.id)
            cloudFiles = try await RelayManager.cloudFiles(appid: game.id).sorted { $0.timeStamp > $1.timeStamp }
        } catch {
            cloudQuota = nil
            cloudFiles = []
        }
        cloudLoading = false
    }

    func refreshWorkshopInstalled(game: Game, steamAppsDir: URL) {
        workshopInstalled = MistWorkshop.installedItems(appid: game.id, steamAppsDir: steamAppsDir)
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
    @Binding var tab: DetailTab
    @ObservedObject var steamAuth: SteamAuthManager
    let steamAppsDir: URL
    let download: DownloadQueueItem?
    let rendererLabel: (Game) -> String
    let commands: GameCommands
    let onBack: () -> Void
    let onInstallWorkshop: (String) -> Void
    let onOpenSettings: () -> Void

    @StateObject private var model = GameDetailModel()

    private var activeDownload: DownloadQueueItem? {
        guard let download, download.state != .done else { return nil }
        return download
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                        .padding(.bottom, 30)
                    TabStrip(items: tabs, selection: tabSelection, look: .underline, title: { $0.title }, detail: tabDetail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(alignment: .bottom) { Hairline() }
                    tabContent
                        .padding(.top, 24)
                }
                .padding(.horizontal, Theme.pagePadding)
                .padding(.top, 26)
                .padding(.bottom, 40)
                .frame(maxWidth: 1000, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: game.id) {
            await model.load(game: game, steamAuth: steamAuth, steamAppsDir: steamAppsDir)
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                Label("Back", systemImage: "chevron.left")
            }
            .buttonStyle(.action(.quiet, compact: true))
            .keyboardShortcut(.cancelAction)
            Spacer()
        }
        .padding(.horizontal, Theme.pagePadding - 9)
        .frame(height: 52)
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

    private func tabDetail(_ item: DetailTab) -> String? {
        guard item == .achievements, !model.achievements.isEmpty else { return nil }
        let unlocked = model.achievements.filter { $0.achieved == 1 }.count
        return "\(unlocked)/\(model.achievements.count)"
    }

    private var credit: String? {
        let parts = [model.details?.developerName, model.details?.releaseYear].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 28) {
            Color.clear
                .frame(width: 148, height: 222)
                .overlay { CoverArt(game: game, monogramSize: 32) }
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            VStack(alignment: .leading, spacing: 0) {
                Text(game.sourceLabel.uppercased())
                    .font(Theme.font(10.5, .semibold))
                    .tracking(0.9)
                    .foregroundStyle(Theme.textTertiary)
                Text(game.name)
                    .font(Theme.font(26, .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .padding(.top, 8)
                if let credit {
                    Text(credit)
                        .font(Theme.font(12.5))
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.top, 5)
                }
                Spacer(minLength: 20)
                actions
                facts
                    .padding(.top, 14)
            }
            .frame(maxWidth: .infinity, minHeight: 222, alignment: .topLeading)
        }
    }

    @ViewBuilder private var actions: some View {
        if let item = activeDownload {
            DownloadStrip(item: item, commands: commands)
                .frame(maxWidth: 440)
        } else {
            HStack(spacing: 8) {
                if game.isInstalled {
                    Button { commands.play(game) } label: {
                        Label(commands.playTitle(for: game), systemImage: "play.fill")
                    }
                    .buttonStyle(.action(.primary))
                } else if game.source == .custom {
                    Button("Locate…") { commands.locate(game) }
                        .buttonStyle(.action(.primary))
                } else {
                    Button { commands.install(game) } label: {
                        Label("Install", systemImage: "arrow.down")
                    }
                    .buttonStyle(.action(.primary))
                }
                if game.isInstalled || game.source == .custom {
                    MoreMenu {
                        GameMenuItems(game: game, commands: commands, includeOpen: false)
                    }
                }
            }
        }
    }

    private var facts: some View {
        var items: [String] = []
        if game.isInstalled {
            items.append(game.hasKnownSize ? game.sizeFormatted : "Installed")
        } else if game.source == .custom {
            items.append("File missing")
        } else {
            items.append(game.isFamilyShared ? "Family shared" : "Not installed")
        }
        if let played = game.playtimeFormatted { items.append("\(played) played") }
        if let last = game.lastPlayedFormatted { items.append("Last played \(last.lowercased())") }
        return Text(items.joined(separator: "  ·  "))
            .font(Theme.font(11.5))
            .foregroundStyle(Theme.textTertiary)
    }

    @ViewBuilder private var tabContent: some View {
        switch tabSelection.wrappedValue {
        case .overview:
            OverviewTab(game: game, details: model.details, rendererLabel: rendererLabel(game), commands: commands)
        case .achievements:
            AchievementsTab(model: model, signedIn: steamAuth.isLoggedIn, onOpenSettings: onOpenSettings)
        case .cloud:
            CloudTab(game: game, model: model)
        case .workshop:
            WorkshopTab(game: game, model: model, steamAuth: steamAuth, steamAppsDir: steamAppsDir,
                        onInstall: onInstallWorkshop)
        case .options:
            OptionsTab(game: game, commands: commands)
        }
    }
}

struct DownloadStrip: View {
    let item: DownloadQueueItem
    let commands: GameCommands

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(DownloadText.status(item))
                    .font(Theme.font(12, .medium))
                    .foregroundStyle(item.isFailed ? Theme.negative : Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                DownloadControls(item: item, commands: commands)
            }
            ProgressLine(value: item.state == .downloading ? item.progress : (item.progress ?? 0), height: 3)
        }
    }
}

enum DownloadText {
    static func status(_ item: DownloadQueueItem) -> String {
        switch item.state {
        case .queued: return "Queued"
        case .paused: return item.progress.map { "Paused at \(Int($0 * 100))%" } ?? "Paused"
        case .failed(let message): return message
        case .done: return "Done"
        case .downloading:
            var parts: [String] = [item.progress.map { "\(Int($0 * 100))%" } ?? "Starting"]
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

private struct OverviewTab: View {
    let game: Game
    let details: SteamAppDetails?
    let rendererLabel: String
    let commands: GameCommands

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            if let summary = details?.short_description, !summary.isEmpty {
                Text(summary)
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.textSecondary)
                    .lineSpacing(4)
                    .frame(maxWidth: 660, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let shots = details?.screenshotURLs, !shots.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(shots.prefix(10)), id: \.self) { shot in
                            FramedImage(url: URL(string: shot), radius: Theme.radius)
                                .frame(width: 264, height: 149)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(title: "Details")
                Panel {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 { Hairline() }
                        InfoRow(label: row.0, value: row.1)
                    }
                    if game.isInstalled {
                        Hairline()
                        InfoRow(label: "Location", value: game.installDir, monospaced: true) {
                            Button("Show in Finder") { commands.reveal(game) }
                                .buttonStyle(.action(.quiet, compact: true))
                        }
                    }
                }
            }
            .frame(maxWidth: 660)
        }
    }

    private var rows: [(String, String)] {
        var list: [(String, String)] = [("Source", game.source == .custom ? "Added manually" : game.sourceLabel)]
        if let developer = details?.developerName { list.append(("Developer", developer)) }
        if let year = details?.releaseYear { list.append(("Released", year)) }
        if let genres = details?.genreNames, !genres.isEmpty { list.append(("Genres", genres.prefix(4).joined(separator: ", "))) }
        list.append(("Renderer", rendererLabel))
        if game.antiCheat != .none { list.append(("Anti-cheat", game.antiCheat.rawValue)) }
        if game.isFamilyShared { list.append(("Ownership", "Family shared")) }
        return list
    }
}

private struct AchievementsTab: View {
    @ObservedObject var model: GameDetailModel
    let signedIn: Bool
    let onOpenSettings: () -> Void

    private var unlocked: Int { model.achievements.filter { $0.achieved == 1 }.count }

    var body: some View {
        if !signedIn {
            EmptyNote(title: "Sign in to Steam to see achievements", actionTitle: "Open Settings", action: onOpenSettings)
                .padding(.top, 30)
        } else if model.achievementsLoading {
            HStack(spacing: 8) {
                Spinner()
                Text("Loading achievements").font(Theme.font(12)).foregroundStyle(Theme.textSecondary)
            }
        } else if let error = model.achievementsError, model.achievements.isEmpty {
            Text(error).font(Theme.font(12)).foregroundStyle(Theme.textSecondary)
        } else if model.achievements.isEmpty {
            Text("This game has no achievements.").font(Theme.font(12)).foregroundStyle(Theme.textSecondary)
        } else {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(unlocked) of \(model.achievements.count) unlocked")
                            .font(Theme.font(13, .medium))
                            .foregroundStyle(Theme.text)
                        Spacer()
                        Text("\(Int(Double(unlocked) / Double(max(1, model.achievements.count)) * 100))%")
                            .font(Theme.digits(12))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    ProgressLine(value: Double(unlocked) / Double(max(1, model.achievements.count)), height: 3)
                }
                .frame(maxWidth: 660)
                LazyVStack(spacing: 0) {
                    ForEach(model.achievements) { achievement in
                        AchievementRow(achievement: achievement)
                        Hairline()
                    }
                }
                .frame(maxWidth: 760)
            }
        }
    }
}

private struct AchievementRow: View {
    let achievement: SteamAchievement

    private var isUnlocked: Bool { achievement.achieved == 1 }

    var body: some View {
        HStack(spacing: 14) {
            RemoteImage(urls: achievement.iconURL.flatMap(URL.init(string:)).map { [$0] } ?? []) {
                ZStack {
                    Theme.raised
                    Image(systemName: isUnlocked ? "checkmark" : "lock")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .frame(width: 34, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusTight + 1, style: .continuous))
            .saturation(isUnlocked ? 1 : 0)
            .opacity(isUnlocked ? 1 : 0.5)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(achievement.name ?? achievement.apiname)
                        .font(Theme.font(12.5, .medium))
                        .foregroundStyle(isUnlocked ? Theme.text : Theme.textSecondary)
                        .lineLimit(1)
                    if achievement.isRecentlyUnlocked {
                        Tag(text: "New", tone: Theme.positive)
                    }
                    if let rarity = achievement.rarityLabel {
                        Tag(text: rarity)
                    }
                }
                if let description = achievement.description, !description.isEmpty {
                    Text(description)
                        .font(Theme.font(11.5))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 12)
            if let percent = achievement.globalPercent {
                Text(String(format: "%.1f%%", percent))
                    .font(Theme.digits(11.5))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.vertical, 10)
    }
}

private struct CloudTab: View {
    let game: Game
    @ObservedObject var model: GameDetailModel
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Panel {
                if let quota = model.cloudQuota {
                    InfoRow(label: "Usage",
                            value: "\(Format.bytes(Int64(quota.existingBytes))) of \(Format.bytes(Int64(quota.maxNumBytes))) · \(quota.existingFiles) files")
                    Hairline()
                }
                InfoRow(label: "Local save", value: model.newestLocalSave(game: game).map(Format.relative) ?? "None found")
                Hairline()
                InfoRow(label: "Cloud save", value: model.newestCloudSave.map(Format.relative) ?? "None found")
            }
            .frame(maxWidth: 660)
            HStack(spacing: 10) {
                Button("Restore from Cloud…") { confirming = true }
                    .buttonStyle(.action(.secondary))
                    .disabled(model.cloudFiles.isEmpty || model.restoring)
                if model.restoring { Spinner() }
            }
            if let message = model.cloudMessage {
                Text(message).font(Theme.font(12)).foregroundStyle(Theme.positive)
            } else if let error = model.cloudError {
                Text(error).font(Theme.font(12)).foregroundStyle(Theme.negative)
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
    let steamAppsDir: URL
    let onInstall: (String) -> Void

    @State private var idInput = ""
    @State private var search = ""
    @State private var requested: Set<String> = []
    @State private var queuedByID = false

    private var parsedID: String? { WorkshopID.parse(idInput) }

    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(title: "Install by ID")
                HStack(spacing: 8) {
                    InputField(placeholder: "Workshop link or item ID", text: $idInput, onSubmit: installByID)
                    Button("Install", action: installByID)
                        .buttonStyle(.action(.secondary))
                        .disabled(parsedID == nil)
                }
                .frame(maxWidth: 560)
                if !idInput.isEmpty && parsedID == nil {
                    Text("No item ID found in that.").font(Theme.font(11.5)).foregroundStyle(Theme.negative)
                } else if queuedByID {
                    Text("Added to downloads.").font(Theme.font(11.5)).foregroundStyle(Theme.positive)
                }
            }

            if !model.workshopInstalled.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel(title: "Downloaded", count: model.workshopInstalled.count)
                    Panel {
                        ForEach(Array(model.workshopInstalled.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { Hairline() }
                            InfoRow(label: "Item", value: item.id, monospaced: true) {
                                Text(item.sizeBytes > 0 ? Format.bytes(item.sizeBytes) : "")
                                    .font(Theme.digits(11.5))
                                    .foregroundStyle(Theme.textTertiary)
                            }
                        }
                    }
                    .frame(maxWidth: 660)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionLabel(title: "Browse")
                    Spacer()
                    SearchField(text: $search, prompt: "Search the Workshop", width: 240) {
                        Task { await model.loadWorkshop(game: game, steamAuth: steamAuth, search: search, reset: true) }
                    }
                }
                .frame(maxWidth: 760)
                browseList
            }
        }
        .task {
            if !model.workshopLoaded {
                await model.loadWorkshop(game: game, steamAuth: steamAuth, search: "", reset: true)
            }
        }
    }

    @ViewBuilder private var browseList: some View {
        if let error = model.workshopError, model.workshopResults.isEmpty {
            Text(error).font(Theme.font(12)).foregroundStyle(Theme.textSecondary)
        } else if model.workshopResults.isEmpty && model.workshopLoading {
            Spinner()
        } else if model.workshopResults.isEmpty {
            Text("No Workshop items found.").font(Theme.font(12)).foregroundStyle(Theme.textSecondary)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                LazyVStack(spacing: 0) {
                    ForEach(model.workshopResults) { item in
                        WorkshopRow(item: item, requested: requested.contains(item.id)) {
                            requested.insert(item.id)
                            onInstall(item.id)
                        }
                        Hairline()
                    }
                }
                .frame(maxWidth: 760)
                if model.workshopHasMore {
                    Button {
                        Task { await model.loadWorkshop(game: game, steamAuth: steamAuth, search: search, reset: false) }
                    } label: {
                        if model.workshopLoading { Spinner() } else { Text("Load more") }
                    }
                    .buttonStyle(.action(.secondary))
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
        HStack(alignment: .center, spacing: 14) {
            FramedImage(url: item.preview_url.flatMap(URL.init(string:)))
                .frame(width: 96, height: 54)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title ?? "Untitled")
                    .font(Theme.font(12.5, .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                if let summary = item.short_description, !summary.isEmpty {
                    Text(summary)
                        .font(Theme.font(11.5))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
                Text(meta)
                    .font(Theme.font(11))
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 12)
            Button(requested ? "Queued" : "Install", action: onInstall)
                .buttonStyle(.action(.secondary, compact: true))
                .disabled(requested)
        }
        .padding(.vertical, 10)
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
        VStack(alignment: .leading, spacing: 30) {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(title: "Launch arguments")
                HStack(spacing: 8) {
                    InputField(placeholder: "-window -novid", text: $arguments, monospaced: true, onSubmit: save)
                    Button(arguments == stored ? "Saved" : "Save", action: save)
                        .buttonStyle(.action(.secondary))
                        .disabled(arguments == stored)
                }
                .frame(maxWidth: 560)
            }

            let alternates = commands.alternates(for: game)
            if !alternates.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel(title: "Launch")
                    HStack(spacing: 8) {
                        ForEach(Array(alternates.enumerated()), id: \.offset) { _, alternate in
                            Button(alternate.title) { commands.run(alternate, for: game) }
                                .buttonStyle(.action(.secondary))
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(title: "Files")
                Panel {
                    InfoRow(label: "Location", value: game.installDir, monospaced: true) {
                        Button("Show in Finder") { commands.reveal(game) }
                            .buttonStyle(.action(.quiet, compact: true))
                    }
                    if game.hasKnownSize {
                        Hairline()
                        InfoRow(label: "Size", value: game.sizeFormatted)
                    }
                }
                .frame(maxWidth: 660)
            }

            Button(game.source == .custom ? "Remove from Mist…" : "Uninstall…") { commands.remove(game) }
                .buttonStyle(.action(.danger))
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
