import SwiftUI

struct StoreEntry: Identifiable {
    let id: String
    let name: String
    let detail: String
    let image: URL?
    var highlight = false
    var actionTitle = "View"
    let action: () -> Void
}

struct StoreIndex: View {
    let entries: [StoreEntry]
    @State private var hovered: String?
    @State private var pointer: CGPoint = .zero
    @State private var width: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(entries) { entry in
                StoreRow(entry: entry, inverted: hovered == entry.id) { inside in
                    if inside { hovered = entry.id } else if hovered == entry.id { hovered = nil }
                }
            }
        }
        .readWidth(into: $width)
        .coordinateSpace(name: "store")
        .onContinuousHover(coordinateSpace: .named("store")) { phase in
            switch phase {
            case .active(let location): pointer = location
            case .ended: hovered = nil
            }
        }
        .overlay(alignment: .topLeading) {
            if let key = hovered, let entry = entries.first(where: { $0.id == key }), let image = entry.image {
                let x = pointer.x + 300 > width ? pointer.x - 290 : pointer.x + 44
                RemoteImage(urls: [image]) { Theme.ink }
                    .frame(width: 252, height: 118)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
                    .rotationEffect(.degrees(-3))
                    .shadow(color: .black.opacity(0.6), radius: 30, y: 18)
                    .offset(x: x, y: pointer.y - 59)
                    .allowsHitTesting(false)
                    .id(key)
            }
        }
    }
}

private struct StoreRow: View {
    let entry: StoreEntry
    let inverted: Bool
    let onHover: (Bool) -> Void

    var body: some View {
        HStack(spacing: 24) {
            Text(entry.name)
                .textStyle(.index, inverted ? Theme.black : Theme.bone)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(entry.detail)
                .textStyle(.meta, inverted ? Theme.black.opacity(0.7) : (entry.highlight ? Theme.bone : Theme.ash))
                .frame(width: 200, alignment: .trailing)
            HStack(spacing: 6) {
                Text(entry.actionTitle).font(Typo.font(14, .bold)).tracking(-0.2)
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(Theme.black)
            .opacity(inverted ? 1 : 0)
            .frame(width: 90, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .frame(height: Space.row)
        .background(inverted ? Theme.bone : .clear)
        .overlay(alignment: .bottom) { Rule() }
        .contentShape(Rectangle())
        .onHover(perform: onHover)
        .onTapGesture(perform: entry.action)
        .animation(.easeOut(duration: 0.1), value: inverted)
    }
}

struct StorePage: View {
    let query: String
    let ownedAppIDs: Set<String>
    let onOpen: (URL) -> Void

    @State private var results: [StoreSearchResult] = []
    @State private var searching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var shelves: [FeaturedCategory] = []
    @State private var loadingShelves = true

    private var needle: String { query.trimmingCharacters(in: .whitespaces) }

    private var lead: FeaturedItem? { shelves.first?.items.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !needle.isEmpty {
                    results(for: needle)
                        .padding(.horizontal, Space.page)
                        .padding(.top, 96)
                } else if loadingShelves {
                    Spinner().padding(.horizontal, Space.page).padding(.top, 120)
                } else if shelves.isEmpty {
                    EmptyMessage(title: "The store didn't load", message: "Check your connection and open the store again.")
                        .padding(.horizontal, Space.page)
                        .padding(.top, 120)
                } else {
                    if let lead {
                        Stage(art: heroURLs(lead.appid), eyebrow: "Steam store  ·  \(shelves.first?.name ?? "")",
                              title: lead.name, meta: [ownedAppIDs.contains(lead.appid) ? "In your library" : lead.priceLabel], height: 560) {
                            Button {
                                open(lead.appid)
                            } label: {
                                Label("View in store", systemImage: "arrow.up.right")
                            }
                            .buttonStyle(.solidLarge)
                        }
                    }
                    VStack(alignment: .leading, spacing: Space.section) {
                        ForEach(shelves, id: \.id) { shelf in
                            VStack(alignment: .leading, spacing: 0) {
                                SectionHead(title: shelf.name, count: shelf.items.count)
                                StoreIndex(entries: shelf.items.map(entry))
                            }
                        }
                    }
                    .padding(.horizontal, Space.page)
                    .padding(.top, 20)
                }
            }
            .padding(.bottom, Space.bottomClearance)
        }
        .background(Theme.black)
        .task {
            shelves = (try? await SteamLibraryService.fetchFeaturedCategories()) ?? []
            loadingShelves = false
        }
        .onChange(of: query) { _, value in
            searchTask?.cancel()
            searchTask = Task { await search(value) }
        }
        .onAppear {
            if !needle.isEmpty { searchTask = Task { await search(query) } }
        }
    }

    private func results(for text: String) -> some View {
        VStack(alignment: .leading, spacing: 32) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\u{201C}\(text)\u{201D}").textStyle(.page)
                if searching { Spinner() } else { Text("\(results.count)").textStyle(.meta, Theme.ash) }
            }
            if results.isEmpty && !searching {
                Text("Nothing on Steam matches.").textStyle(.body, Theme.ash)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Rule(color: Theme.ruleStrong)
                    StoreIndex(entries: results.map { item in
                        StoreEntry(id: item.appid, name: item.name,
                                   detail: ownedAppIDs.contains(item.appid) ? "In your library" : item.priceLabel,
                                   image: item.tiny_image.flatMap(URL.init(string:)),
                                   highlight: ownedAppIDs.contains(item.appid)) { open(item.appid) }
                    })
                }
            }
        }
    }

    private func entry(_ item: FeaturedItem) -> StoreEntry {
        StoreEntry(id: item.appid, name: item.name,
                   detail: ownedAppIDs.contains(item.appid) ? "In your library" : item.priceLabel,
                   image: item.imageURL.flatMap(URL.init(string:)),
                   highlight: item.discounted == true || ownedAppIDs.contains(item.appid)) { open(item.appid) }
    }

    private func heroURLs(_ appid: String) -> [URL] {
        [SteamLibraryService.heroURL(forAppID: appid),
         SteamLibraryService.coverURL(forAppID: appid).replacingOccurrences(of: "library_600x900.jpg", with: "header.jpg")]
            .compactMap(URL.init(string:))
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
    @State private var claimed: Set<String> = []

    private var current: [EpicFreeGame] { games.filter(\.isCurrentlyFree) }
    private var upcoming: [EpicFreeGame] { games.filter { !$0.isCurrentlyFree } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if loading {
                    Spinner().padding(.horizontal, Space.page).padding(.top, 120)
                } else if games.isEmpty {
                    EmptyMessage(title: "Free games didn't load", message: "Check your connection and open this page again.")
                        .padding(.horizontal, Space.page)
                        .padding(.top, 120)
                } else {
                    if let lead = current.first ?? games.first {
                        Stage(art: lead.imageURL.flatMap(URL.init(string:)).map { [$0] } ?? [],
                              eyebrow: lead.isCurrentlyFree ? "Free on Epic now" : "Free on Epic soon",
                              title: lead.title, meta: [timing(lead)], height: 560) {
                            claimButton(lead, large: true)
                        }
                    }
                    VStack(alignment: .leading, spacing: Space.section) {
                        if !current.isEmpty { section("Free now", current) }
                        if !upcoming.isEmpty { section("Coming up", upcoming) }
                    }
                    .padding(.horizontal, Space.page)
                    .padding(.top, 20)
                }
            }
            .padding(.bottom, Space.bottomClearance)
        }
        .background(Theme.black)
        .task {
            games = await EpicPromotionsService.fetchFreeGames()
            claimed = Set(games.map(\.id).filter(ClaimedPromotions.contains))
            loading = false
        }
    }

    @ViewBuilder private func claimButton(_ game: EpicFreeGame, large: Bool) -> some View {
        if game.isCurrentlyFree, let url = game.claimURL {
            if claimed.contains(game.id) {
                Text("Claimed").textStyle(.button, Theme.ash)
            } else {
                Button {
                    claim(game, url: url)
                } label: {
                    Label("Claim on Epic", systemImage: "arrow.up.right")
                }
                .buttonStyle(MistButtonStyle(look: .solid, large: large))
            }
        }
    }

    private func section(_ title: String, _ items: [EpicFreeGame]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: title, count: items.count)
            StoreIndex(entries: items.map { game in
                StoreEntry(id: game.id, name: game.title,
                           detail: claimed.contains(game.id) ? "Claimed" : timing(game),
                           image: game.imageURL.flatMap(URL.init(string:)),
                           highlight: game.isCurrentlyFree,
                           actionTitle: game.isCurrentlyFree ? "Claim" : "View") {
                    if let url = game.claimURL {
                        if game.isCurrentlyFree { claim(game, url: url) } else { onOpen(url) }
                    }
                }
            })
        }
    }

    private func claim(_ game: EpicFreeGame, url: URL) {
        onOpen(url)
        ClaimedPromotions.insert(game.id)
        claimed.insert(game.id)
    }

    private func timing(_ game: EpicFreeGame) -> String {
        guard let end = game.endDate else { return game.isCurrentlyFree ? "Free now" : "Coming soon" }
        let date = end.formatted(.dateTime.month(.abbreviated).day())
        return game.isCurrentlyFree ? "Free until \(date)" : "Coming soon"
    }
}
