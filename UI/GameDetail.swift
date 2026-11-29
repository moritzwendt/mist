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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Stage(art: game.heroCandidates, fallbackGame: game, eyebrow: eyebrow, title: game.name, meta: [], height: 620) {
                    GameStageActions(game: game, download: download, commands: commands)
                }
                VStack(alignment: .leading, spacing: 40) {
                    readouts
                    VStack(alignment: .leading, spacing: 0) {
                        InlineTabs(items: tabs, selection: tabSelection, large: true, title: \.title) { item in
                            item == .achievements && !model.achievements.isEmpty ? model.achievements.count : nil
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
        .task(id: game.id) {
            await model.load(game: game, steamAuth: steamAuth, steamAppsDir: steamAppsDir)
        }
    }

    private var eyebrow: String {
        var parts = [game.sourceLabel]
        if let developer = model.details?.developerName { parts.append(developer) }
        if let year = model.details?.releaseYear { parts.append(year) }
        return parts.joined(separator: "  ·  ")
    }

    private var readouts: some View {
        HStack(alignment: .top, spacing: 24) {
            Readout(label: "Played", value: game.playtimeFormatted ?? "Not yet")
            Readout(label: "Last played", value: game.lastPlayedFormatted ?? "Never")
            Readout(label: "On disk", value: game.isInstalled ? (game.hasKnownSize ? game.sizeFormatted : "Installed") : "Not installed")
            Readout(label: "Achievements", value: model.achievements.isEmpty ? "None" : "\(model.unlockedCount) of \(model.achievements.count)")
            Readout(label: "Runs with", value: rendererLabel)
        }
        .padding(.vertical, 22)
        .overlay(alignment: .bottom) { Rule() }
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

    @ViewBuilder private var tabContent: some View {
        switch tabSelection.wrappedValue {
        case .overview:
            OverviewTab(game: game, details: model.details, commands: commands)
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
}

private struct OverviewTab: View {
    let game: Game
    let details: SteamAppDetails?
    let commands: GameCommands

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            if let summary = details?.short_description, !summary.isEmpty {
                Text(summary)
                    .font(Typo.font(22))
                    .tracking(-0.4)
                    .lineSpacing(6)
                    .foregroundStyle(Theme.bone)
                    .frame(maxWidth: 760, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else if game.source != .steam {
                Text(game.source == .custom ? "An app you added from your Mac." : "No store details for this game.")
                    .textStyle(.heading, Theme.ash)
            }
            if let shots = details?.screenshotURLs, !shots.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Array(shots.prefix(10)), id: \.self) { shot in
                            Framed {
                                RemoteImage(urls: URL(string: shot).map { [$0] } ?? []) { Theme.ink }
                            }
                            .frame(width: 380, height: 214)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                if let genres = details?.genreNames, !genres.isEmpty {
                    LineRow(title: "Genres", value: genres.prefix(4).joined(separator: ", "))
                }
                if let developer = details?.developerName { LineRow(title: "Developer", value: developer) }
                if let year = details?.releaseYear { LineRow(title: "Released", value: year) }
                if game.antiCheat != .none { LineRow(title: "Anti-cheat", value: game.antiCheat.rawValue) }
                if game.isInstalled {
                    LineRow(title: "Folder", value: game.installDir) {
                        Button("Show in Finder") { commands.reveal(game) }.buttonStyle(.textual)
                    }
                }
            }
            .frame(maxWidth: 900)
        }
    }
}

private struct AchievementsTab: View {
    @ObservedObject var model: GameDetailModel
    let signedIn: Bool
    let onOpenSettings: () -> Void

    var body: some View {
        if !signedIn {
            VStack(alignment: .leading, spacing: 16) {
                Text("Sign in to Steam to see your achievements.").textStyle(.heading, Theme.ash)
                Button("Open settings", action: onOpenSettings).buttonStyle(.outline)
            }
        } else if model.achievementsLoading {
            HStack(spacing: 10) {
                Spinner()
                Text("Loading achievements").textStyle(.body, Theme.ash)
            }
        } else if let error = model.achievementsError, model.achievements.isEmpty {
            Text(error).textStyle(.heading, Theme.ash)
        } else if model.achievements.isEmpty {
            Text("This game has no achievements.").textStyle(.heading, Theme.ash)
        } else {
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
                    .padding(.bottom, 20)
                LazyVStack(spacing: 0) {
                    ForEach(model.achievements) { achievement in
                        AchievementRow(achievement: achievement)
                    }
                }
            }
            .frame(maxWidth: 980)
        }
    }
}

private struct AchievementRow: View {
    let achievement: SteamAchievement
    private var unlocked: Bool { achievement.achieved == 1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 20) {
                RemoteImage(urls: achievement.iconURL.flatMap(URL.init(string:)).map { [$0] } ?? []) {
                    ZStack {
                        Theme.ink
                        Image(systemName: unlocked ? "checkmark" : "lock")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.smoke)
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
                .saturation(unlocked ? 1 : 0)
                .opacity(unlocked ? 1 : 0.4)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(achievement.name ?? achievement.apiname)
                            .textStyle(.heading, unlocked ? Theme.bone : Theme.ash)
                            .lineLimit(1)
                        if achievement.isRecentlyUnlocked { Text("New").textStyle(.label, Theme.bone) }
                        if let rarity = achievement.rarityLabel { Text(rarity).textStyle(.label, Theme.ash) }
                    }
                    if let description = achievement.description, !description.isEmpty {
                        Text(description).textStyle(.meta, Theme.ash).lineLimit(2)
                    }
                }
                Spacer(minLength: 20)
                if let percent = achievement.globalPercent {
                    Text(String(format: "%.1f%%", percent)).textStyle(.meta, Theme.ash)
                }
            }
            .padding(.vertical, 14)
            Rule()
        }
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
    @ObservedObject var steamAuth: SteamAuthManager
    let onInstall: (String) -> Void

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
                        LineRow(title: item.id, value: item.sizeBytes > 0 ? Format.bytes(item.sizeBytes) : nil)
                    }
                }
                .frame(maxWidth: 760)
            }

            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Browse").textStyle(.heading)
                    Spacer()
                    Field(placeholder: "Search the Workshop", text: $search) {
                        Task { await model.loadWorkshop(game: game, steamAuth: steamAuth, search: search, reset: true) }
                    }
                    .frame(width: 320)
                }
                Rule(color: Theme.ruleStrong)
                browseList
            }
            .frame(maxWidth: 980)
        }
        .task {
            if !model.workshopLoaded {
                await model.loadWorkshop(game: game, steamAuth: steamAuth, search: "", reset: true)
            }
        }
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
                    }
                }
                if model.workshopHasMore {
                    Button(model.workshopLoading ? "Loading…" : "Load more") {
                        Task { await model.loadWorkshop(game: game, steamAuth: steamAuth, search: search, reset: false) }
                    }
                    .buttonStyle(.outline)
                    .disabled(model.workshopLoading)
                    .padding(.top, 24)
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
        VStack(spacing: 0) {
            HStack(spacing: 20) {
                Framed {
                    RemoteImage(urls: item.preview_url.flatMap(URL.init(string:)).map { [$0] } ?? []) { Theme.ink }
                }
                .frame(width: 120, height: 68)
                .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title ?? "Untitled").textStyle(.heading).lineLimit(1)
                    Text(meta).textStyle(.meta, Theme.ash).lineLimit(1)
                }
                Spacer(minLength: 20)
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
        if let size = item.sizeFormatted { parts.append(size) }
        if let summary = item.short_description, !summary.isEmpty { parts.append(summary) }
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
