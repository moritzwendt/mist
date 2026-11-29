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

    private var needle: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.section) {
                PageTitle(eyebrow: "Discover", title: "Store")
                content
            }
            .padding(.horizontal, Space.page)
            .padding(.top, Space.xl)
            .padding(.bottom, Space.capsuleClearance)
        }
        .background(Theme.canvas)
        .navigationTitle("Store")
        .searchable(text: $query, placement: .toolbar, prompt: "Search Steam")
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
        if !needle.isEmpty {
            VStack(alignment: .leading, spacing: Space.l) {
                SectionRule(title: "Results", count: results.count)
                if results.isEmpty && searching {
                    Spinner()
                } else if results.isEmpty {
                    EmptyState(title: "No results for \u{201C}\(needle)\u{201D}").padding(.top, Space.xxl)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(results) { item in
                            StoreResultRow(item: item, owned: ownedAppIDs.contains(item.appid)) { open(item.appid) }
                            Hairline()
                        }
                    }
                }
            }
        } else if loadingShelves {
            Spinner().frame(maxWidth: .infinity).padding(.top, Space.huge)
        } else if shelves.isEmpty {
            EmptyState(title: "The store couldn't be loaded").padding(.top, Space.huge)
        } else {
            ForEach(shelves, id: \.id) { shelf in
                VStack(alignment: .leading, spacing: Space.l) {
                    SectionRule(title: shelf.name, count: shelf.items.count)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: Space.l) {
                            ForEach(shelf.items) { item in
                                ShelfCard(item: item, owned: ownedAppIDs.contains(item.appid)) { open(item.appid) }
                            }
                        }
                    }
                    .scrollClipDisabled()
                }
            }
        }
    }

    private func open(_ appid: String) {
        if let url = URL(string: "https://store.steampowered.com/app/\(appid)") { onOpen(url) }
    }

    private func search(_ text: String) async {
        try? await Task.sleep(nanoseconds: 320_000_000)
        guard !Task.isCancelled else { return }
        let value = text.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else {
            await MainActor.run {
                results = []
                searching = false
            }
            return
        }
        await MainActor.run { searching = true }
        let found = (try? await SteamLibraryService.searchStore(query: value)) ?? []
        guard !Task.isCancelled else { return }
        await MainActor.run {
            results = found
            searching = false
        }
    }
}

private struct ShelfCard: View {
    let item: FeaturedItem
    let owned: Bool
    let onOpen: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 10) {
                RemoteImage(urls: item.imageURL.flatMap(URL.init(string:)).map { [$0] } ?? []) { Theme.raised }
                    .frame(width: 256, height: 120)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.media, style: .continuous)
                            .strokeBorder(hovering ? Theme.lineStrong : Theme.line, lineWidth: 1)
                    )
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name).textStyle(.headline).lineLimit(1)
                    Text(owned ? "In library" : item.priceLabel)
                        .textStyle(.data, owned ? Theme.positive : (item.discounted == true ? Theme.text : Theme.textTertiary))
                }
            }
            .frame(width: 256, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            HStack(spacing: Space.l) {
                Thumbnail(url: item.tiny_image.flatMap(URL.init(string:)), radius: Radius.tag)
                    .frame(width: 120, height: 45)
                Text(item.name).textStyle(.headline).lineLimit(1)
                Spacer(minLength: Space.l)
                Text(owned ? "In library" : item.priceLabel)
                    .textStyle(.data, owned ? Theme.positive : Theme.textSecondary)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hovering ? Theme.text : Theme.textTertiary)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.m)
            .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Color.white.opacity(hovering ? 0.04 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
        ScrollView {
            VStack(alignment: .leading, spacing: Space.section) {
                PageTitle(eyebrow: "Discover", title: "Free Games")
                if loading {
                    Spinner().frame(maxWidth: .infinity).padding(.top, Space.huge)
                } else if games.isEmpty {
                    EmptyState(title: "Free games couldn't be loaded").padding(.top, Space.huge)
                } else {
                    if !current.isEmpty { grid("Free now", current) }
                    if !upcoming.isEmpty { grid("Coming up", upcoming) }
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.top, Space.xl)
            .padding(.bottom, Space.capsuleClearance)
        }
        .background(Theme.canvas)
        .navigationTitle("Free Games")
        .task {
            games = await EpicPromotionsService.fetchFreeGames()
            loading = false
        }
    }

    private func grid(_ title: String, _ items: [EpicFreeGame]) -> some View {
        VStack(alignment: .leading, spacing: Space.l) {
            SectionRule(title: title, count: items.count)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280, maximum: 360), spacing: Space.xl, alignment: .top)],
                      alignment: .leading, spacing: Space.xxl) {
                ForEach(items) { game in
                    FreeGameCard(game: game, onOpen: onOpen)
                }
            }
        }
    }
}

private struct FreeGameCard: View {
    let game: EpicFreeGame
    let onOpen: (URL) -> Void
    @State private var claimed: Bool

    init(game: EpicFreeGame, onOpen: @escaping (URL) -> Void) {
        self.game = game
        self.onOpen = onOpen
        _claimed = State(initialValue: ClaimedPromotions.contains(game.id))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Color.clear
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay { RemoteImage(urls: game.imageURL.flatMap(URL.init(string:)).map { [$0] } ?? []) { Theme.raised } }
                .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.media, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            HStack(alignment: .center, spacing: Space.m) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(game.title).textStyle(.headline).lineLimit(1)
                    Text(timing).textStyle(.data, Theme.textTertiary)
                }
                Spacer(minLength: Space.s)
                if game.isCurrentlyFree, let url = game.claimURL {
                    if claimed {
                        HStack(spacing: 6) {
                            StatusDot(color: Theme.positive, size: 5)
                            Text("Claimed").textStyle(.data, Theme.textSecondary)
                        }
                    } else {
                        SecondaryButton(title: "Claim", symbol: "arrow.up.right") {
                            onOpen(url)
                            ClaimedPromotions.insert(game.id)
                            claimed = true
                        }
                    }
                }
            }
        }
    }

    private var timing: String {
        guard let end = game.endDate else { return game.isCurrentlyFree ? "Free now" : "Coming soon" }
        let date = end.formatted(.dateTime.month(.abbreviated).day())
        return game.isCurrentlyFree ? "Free until \(date)" : "Coming soon"
    }
}
