import SwiftUI

struct StorePage: View {
    let ownedAppIDs: Set<String>
    let onOpen: (URL) -> Void

    @State private var query = ""
    @State private var results: [StoreSearchResult] = []
    @State private var searching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var shelves: [FeaturedCategory] = []
    @State private var loadingShelves = true

    private var trimmed: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Store") {
                HStack(spacing: 8) {
                    if searching { Spinner() }
                    SearchField(text: $query, prompt: "Search Steam", width: 240)
                }
            }
            .padding(.horizontal, Theme.pagePadding)
            .padding(.top, 20)
            .padding(.bottom, 14)
            Hairline()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .task {
            shelves = (try? await SteamLibraryService.fetchFeaturedCategories()) ?? []
            loadingShelves = false
        }
        .onChange(of: query) { _, value in
            searchTask?.cancel()
            searchTask = Task { await search(value) }
        }
    }

    @ViewBuilder private var content: some View {
        if !trimmed.isEmpty {
            if results.isEmpty && !searching {
                EmptyNote(title: "No results for \u{201C}\(trimmed)\u{201D}")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(results) { item in
                            StoreResultRow(item: item, owned: ownedAppIDs.contains(item.appid)) {
                                if let url = URL(string: "https://store.steampowered.com/app/\(item.appid)") { onOpen(url) }
                            }
                            Hairline()
                        }
                    }
                    .padding(.horizontal, Theme.pagePadding)
                    .padding(.vertical, 16)
                    .frame(maxWidth: 900, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        } else if loadingShelves {
            Spinner().frame(maxHeight: .infinity)
        } else if shelves.isEmpty {
            EmptyNote(title: "The store couldn't be loaded")
                .frame(maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    ForEach(shelves, id: \.id) { shelf in
                        VStack(alignment: .leading, spacing: 12) {
                            SectionLabel(title: shelf.name)
                                .padding(.horizontal, Theme.pagePadding)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(alignment: .top, spacing: 16) {
                                    ForEach(shelf.items) { item in
                                        ShelfItem(item: item, owned: ownedAppIDs.contains(item.appid)) {
                                            if let url = URL(string: "https://store.steampowered.com/app/\(item.appid)") { onOpen(url) }
                                        }
                                    }
                                }
                                .padding(.horizontal, Theme.pagePadding)
                            }
                        }
                    }
                }
                .padding(.vertical, 24)
            }
        }
    }

    private func search(_ text: String) async {
        try? await Task.sleep(nanoseconds: 320_000_000)
        guard !Task.isCancelled else { return }
        let needle = text.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else {
            await MainActor.run {
                results = []
                searching = false
            }
            return
        }
        await MainActor.run { searching = true }
        let found = (try? await SteamLibraryService.searchStore(query: needle)) ?? []
        guard !Task.isCancelled else { return }
        await MainActor.run {
            results = found
            searching = false
        }
    }
}

private struct ShelfItem: View {
    let item: FeaturedItem
    let owned: Bool
    let onOpen: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 8) {
                FramedImage(url: item.imageURL.flatMap(URL.init(string:)), radius: Theme.radius)
                    .frame(width: 196, height: 92)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                            .strokeBorder(hovering ? Theme.lineStrong : .clear, lineWidth: 1)
                    )
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(Theme.font(12, .medium))
                        .foregroundStyle(hovering ? Theme.text : Theme.text.opacity(0.9))
                        .lineLimit(1)
                    Text(owned ? "In library" : item.priceLabel)
                        .font(Theme.font(11))
                        .foregroundStyle(owned ? Theme.positive : item.discounted == true ? Theme.text : Theme.textTertiary)
                }
            }
            .frame(width: 196, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
    }
}

private struct StoreResultRow: View {
    let item: StoreSearchResult
    let owned: Bool
    let onOpen: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 14) {
                FramedImage(url: item.tiny_image.flatMap(URL.init(string:)))
                    .frame(width: 96, height: 36)
                Text(item.name)
                    .font(Theme.font(12.5, .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Text(owned ? "In library" : item.priceLabel)
                    .font(Theme.font(11.5))
                    .foregroundStyle(owned ? Theme.positive : Theme.textSecondary)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(hovering ? Theme.text : Theme.textTertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: 52)
            .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(hovering ? Theme.raised : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
    }
}

enum ClaimedPromotions {
    private static let key = "claimedEpicFreeGameIDs"

    static func contains(_ id: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).contains(id)
    }

    static func insert(_ id: String) {
        var ids = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        ids.insert(id)
        UserDefaults.standard.set(Array(ids), forKey: key)
    }
}

struct FreeGamesPage: View {
    let onOpen: (URL) -> Void
    @State private var games: [EpicFreeGame] = []
    @State private var loading = true

    private var current: [EpicFreeGame] { games.filter(\.isCurrentlyFree) }
    private var upcoming: [EpicFreeGame] { games.filter { !$0.isCurrentlyFree } }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Free Games")
                .padding(.horizontal, Theme.pagePadding)
                .padding(.top, 20)
                .padding(.bottom, 14)
            Hairline()
            Group {
                if loading {
                    Spinner().frame(maxHeight: .infinity)
                } else if games.isEmpty {
                    EmptyNote(title: "Free games couldn't be loaded").frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 30) {
                            if !current.isEmpty { list("Free now", current) }
                            if !upcoming.isEmpty { list("Coming up", upcoming) }
                        }
                        .padding(.horizontal, Theme.pagePadding)
                        .padding(.vertical, 24)
                        .frame(maxWidth: 900, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .task {
            games = await EpicPromotionsService.fetchFreeGames()
            loading = false
        }
    }

    private func list(_ title: String, _ items: [EpicFreeGame]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: title, count: items.count)
            LazyVStack(spacing: 0) {
                ForEach(items) { game in
                    FreeGameRow(game: game, onOpen: onOpen)
                    Hairline()
                }
            }
        }
    }
}

private struct FreeGameRow: View {
    let game: EpicFreeGame
    let onOpen: (URL) -> Void
    @State private var claimed: Bool

    init(game: EpicFreeGame, onOpen: @escaping (URL) -> Void) {
        self.game = game
        self.onOpen = onOpen
        _claimed = State(initialValue: ClaimedPromotions.contains(game.id))
    }

    var body: some View {
        HStack(spacing: 16) {
            FramedImage(url: game.imageURL.flatMap(URL.init(string:)), radius: Theme.radius)
                .frame(width: 144, height: 81)
            VStack(alignment: .leading, spacing: 5) {
                Text(game.title)
                    .font(Theme.font(13, .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(timing)
                    .font(Theme.font(11.5))
                    .foregroundStyle(Theme.textTertiary)
            }
            Spacer(minLength: 12)
            if game.isCurrentlyFree, let url = game.claimURL {
                if claimed {
                    HStack(spacing: 6) {
                        StatusDot(color: Theme.positive)
                        Text("Claimed").font(Theme.font(12)).foregroundStyle(Theme.textSecondary)
                    }
                } else {
                    Button {
                        onOpen(url)
                        ClaimedPromotions.insert(game.id)
                        claimed = true
                    } label: {
                        Label("Claim", systemImage: "arrow.up.right")
                    }
                    .buttonStyle(.action(.secondary, compact: true))
                }
            }
        }
        .padding(.vertical, 12)
    }

    private var timing: String {
        guard let end = game.endDate else { return game.isCurrentlyFree ? "Free now" : "Coming soon" }
        return game.isCurrentlyFree ? "Free until \(end.formatted(date: .abbreviated, time: .omitted))" : "Coming soon"
    }
}

struct DownloadsPage: View {
    @ObservedObject var downloads: SteamDownloadManager
    @ObservedObject var processManager: ProcessManager

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Downloads", count: downloads.queue.count + (processManager.epicInstalling ? 1 : 0))
                .padding(.horizontal, Theme.pagePadding)
                .padding(.top, 20)
                .padding(.bottom, 14)
            Hairline()
            if downloads.queue.isEmpty && !processManager.epicInstalling {
                EmptyNote(title: "No downloads")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if processManager.epicInstalling {
                            EpicInstallRow(status: processManager.epicInstallProgress)
                            Hairline()
                        }
                        ForEach(Array(downloads.queue.enumerated()), id: \.element.id) { index, item in
                            QueueRow(item: item,
                                     isFirst: index == 0,
                                     isLast: index == downloads.queue.count - 1,
                                     downloads: downloads)
                            Hairline()
                        }
                    }
                    .padding(.horizontal, Theme.pagePadding)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 900, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

private struct EpicInstallRow: View {
    let status: String

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: Theme.radiusTight, style: .continuous)
                .fill(Theme.raised)
                .frame(width: 30, height: 45)
            VStack(alignment: .leading, spacing: 7) {
                Text("Epic install")
                    .font(Theme.font(12.5, .medium))
                    .foregroundStyle(Theme.text)
                Text(status.isEmpty ? "Starting" : status)
                    .font(Theme.font(11.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                ProgressLine(value: nil, height: 2)
                    .frame(maxWidth: 360)
            }
            Spacer()
        }
        .padding(.vertical, 12)
    }
}

private struct QueueRow: View {
    let item: DownloadQueueItem
    let isFirst: Bool
    let isLast: Bool
    @ObservedObject var downloads: SteamDownloadManager

    var body: some View {
        HStack(spacing: 14) {
            FramedImage(url: item.coverURL)
                .frame(width: 30, height: 45)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(item.name)
                        .font(Theme.font(12.5, .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    if item.pubfileID != nil {
                        Tag(text: "Workshop")
                    }
                }
                Text(DownloadText.status(item))
                    .font(Theme.font(11.5))
                    .foregroundStyle(item.isFailed ? Theme.negative : Theme.textSecondary)
                    .lineLimit(2)
                if item.state == .downloading || item.state == .paused {
                    ProgressLine(value: item.state == .downloading ? item.progress : (item.progress ?? 0), height: 2)
                        .frame(maxWidth: 360)
                }
            }
            Spacer(minLength: 12)
            HStack(spacing: 2) {
                switch item.state {
                case .downloading:
                    IconButton(symbol: "pause.fill", label: "Pause") { downloads.pause(id: item.id) }
                case .paused:
                    IconButton(symbol: "play.fill", label: "Resume") { downloads.resume(id: item.id) }
                case .failed:
                    IconButton(symbol: "arrow.clockwise", label: "Retry") { downloads.retry(id: item.id) }
                case .queued, .done:
                    EmptyView()
                }
                IconButton(symbol: "arrow.up", label: "Move up") { downloads.moveUp(id: item.id) }
                    .disabled(isFirst)
                IconButton(symbol: "arrow.down", label: "Move down") { downloads.moveDown(id: item.id) }
                    .disabled(isLast)
                IconButton(symbol: "xmark", label: "Cancel") { downloads.cancel(id: item.id) }
            }
        }
        .padding(.vertical, 12)
    }
}
