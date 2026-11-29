import SwiftUI

struct LibraryPage: View {
    let scope: LibraryScope
    let games: [Game]
    let query: String
    @Binding var facet: LibraryFacet
    @Binding var featuredKey: String?
    let needsSignIn: Bool
    let downloadStates: [String: DownloadQueueItem]
    let focusedID: String?
    let commands: GameCommands
    let onOpenSettings: () -> Void
    let onAddApp: () -> Void

    private var needle: String { query.trimmingCharacters(in: .whitespaces) }

    private var facets: [LibraryFacet] {
        let hasShared = games.contains(where: \.isFamilyShared)
        return LibraryFacet.allCases.filter { item in
            switch item {
            case .all: return true
            case .installed, .available: return scope != .installed
            case .shared: return hasShared
            }
        }
    }

    private var activeFacet: LibraryFacet { facets.contains(facet) ? facet : .all }

    private var filtered: [Game] {
        games.filter { game in
            activeFacet.contains(game) && (needle.isEmpty || game.name.localizedCaseInsensitiveContains(needle))
        }
    }

    private var featured: Game? {
        if let featuredKey, let match = games.first(where: { $0.routeKey == featuredKey }) { return match }
        let installed = games.filter(\.isInstalled)
        return installed.max { ($0.lastPlayed ?? .distantPast) < ($1.lastPlayed ?? .distantPast) } ?? installed.first ?? games.first
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if games.isEmpty {
                        empty
                            .padding(.horizontal, Space.page)
                            .padding(.top, 120)
                    } else if !needle.isEmpty {
                        results
                            .padding(.horizontal, Space.page)
                            .padding(.top, 96)
                    } else {
                        if let featured {
                            Stage(art: featured.heroCandidates, fallbackGame: featured, eyebrow: eyebrow(for: featured),
                                  title: featured.name, meta: meta(for: featured), height: 580) {
                                GameStageActions(game: featured, download: downloadStates[featured.id], commands: commands) {
                                    commands.open(featured, .overview)
                                }
                            }
                            .id("stage")
                        }
                        index
                            .padding(.horizontal, Space.page)
                            .padding(.top, 12)
                    }
                }
                .padding(.bottom, Space.bottomClearance)
            }
            .onChange(of: featuredKey) { _, _ in
                withAnimation(.easeInOut(duration: 0.45)) { proxy.scrollTo("stage", anchor: .top) }
            }
            .onChange(of: focusedID) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .background(Theme.black)
    }

    private var index: some View {
        VStack(alignment: .leading, spacing: 32) {
            HStack(alignment: .firstTextBaseline) {
                InlineTabs(items: facets, selection: $facet, large: true, title: \.title) { item in
                    games.filter(item.contains).count
                }
                Spacer()
                Button(action: onAddApp) {
                    Label("Add app", systemImage: "plus")
                }
                .buttonStyle(.textual)
            }
            if filtered.isEmpty {
                Text("Nothing here").textStyle(.heading, Theme.ash).padding(.vertical, 40)
            } else {
                GameIndex(games: filtered, sectioned: activeFacet == .all, featuredKey: featured?.routeKey,
                          downloadStates: downloadStates, focusedID: focusedID, commands: commands) { game in
                    featuredKey = game.routeKey
                }
            }
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 32) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\u{201C}\(needle)\u{201D}").textStyle(.page)
                Text("\(filtered.count)").textStyle(.meta, Theme.ash)
            }
            if filtered.isEmpty {
                Text("Nothing in your library matches.").textStyle(.body, Theme.ash)
            } else {
                GameIndex(games: filtered, sectioned: false, featuredKey: nil, downloadStates: downloadStates,
                          focusedID: focusedID, commands: commands) { game in
                    commands.open(game, .overview)
                }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if scope == .custom {
            EmptyMessage(title: "No apps yet", message: "Add any Windows program to launch it from Mist.") {
                Button("Add app…", action: onAddApp).buttonStyle(.solidLarge)
            }
        } else if needsSignIn {
            EmptyMessage(title: "Connect an account", message: "Sign in to Steam or Epic to see your games here.") {
                Button("Open settings", action: onOpenSettings).buttonStyle(.solidLarge)
            }
        } else if scope == .installed {
            EmptyMessage(title: "Nothing installed yet")
        } else {
            EmptyMessage(title: "No games yet")
        }
    }

    private func eyebrow(for game: Game) -> String {
        var parts = [game.sourceLabel]
        if game.isFamilyShared { parts.append("Family shared") }
        if game.antiCheat != .none { parts.append(game.antiCheat.rawValue) }
        return parts.joined(separator: "  ·  ")
    }

    private func meta(for game: Game) -> [String] {
        var parts: [String] = []
        if let played = game.playtimeFormatted { parts.append("\(played) played") }
        if game.isInstalled && game.hasKnownSize { parts.append(game.sizeFormatted) }
        if let last = game.lastPlayedFormatted { parts.append("Last played \(last.lowercased())") }
        if parts.isEmpty { parts.append(game.isInstalled ? "Installed" : "Not installed") }
        return parts
    }
}

struct GameIndex: View {
    let games: [Game]
    let sectioned: Bool
    let featuredKey: String?
    let downloadStates: [String: DownloadQueueItem]
    let focusedID: String?
    let commands: GameCommands
    let onSelect: (Game) -> Void

    @State private var hovered: String?
    @State private var pointer: CGPoint = .zero
    @State private var width: CGFloat = 0

    private var installed: [Game] { games.filter(\.isInstalled) }
    private var rest: [Game] { games.filter { !$0.isInstalled } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            IndexColumns()
            if sectioned {
                if !installed.isEmpty { group("Installed", installed) }
                if !rest.isEmpty { group("Not installed", rest) }
            } else {
                Rule(color: Theme.ruleStrong)
                rows(games)
            }
        }
        .readWidth(into: $width)
        .coordinateSpace(name: "index")
        .onContinuousHover(coordinateSpace: .named("index")) { phase in
            switch phase {
            case .active(let location): pointer = location
            case .ended: hovered = nil
            }
        }
        .overlay(alignment: .topLeading) { floatingCover }
    }

    private func group(_ title: String, _ items: [Game]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).textStyle(.label, Theme.ash)
                Text("\(items.count)").textStyle(.meta, Theme.smoke)
            }
            .padding(.horizontal, 16)
            .padding(.top, 36)
            .padding(.bottom, 10)
            Rule(color: Theme.ruleStrong)
            rows(items)
        }
    }

    private func rows(_ items: [Game]) -> some View {
        ForEach(items) { game in
            IndexRow(game: game,
                     download: downloadStates[game.id],
                     featured: game.routeKey == featuredKey,
                     inverted: hovered == game.routeKey || focusedID == game.id,
                     commands: commands,
                     onHover: { inside in
                         if inside { hovered = game.routeKey } else if hovered == game.routeKey { hovered = nil }
                     },
                     onSelect: { onSelect(game) })
                .id(game.id)
        }
    }

    @ViewBuilder private var floatingCover: some View {
        if let key = hovered, let game = games.first(where: { $0.routeKey == key }) {
            let x = pointer.x + 220 > width ? pointer.x - 200 : pointer.x + 44
            CoverArt(game: game)
                .frame(width: 156, height: 234)
                .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
                .rotationEffect(.degrees(-4))
                .shadow(color: .black.opacity(0.6), radius: 30, y: 18)
                .offset(x: x, y: pointer.y - 117)
                .allowsHitTesting(false)
                .transition(.opacity)
                .id(key)
        }
    }
}

private struct IndexColumns: View {
    var body: some View {
        HStack(spacing: 24) {
            Text("Title").frame(maxWidth: .infinity, alignment: .leading)
            Text("Source").frame(width: 80, alignment: .leading)
            Text("Played").frame(width: 90, alignment: .trailing)
            Text("Size").frame(width: 80, alignment: .trailing)
            Text("Status").frame(width: 150, alignment: .leading)
            Color.clear.frame(width: 100, height: 1)
        }
        .textStyle(.meta, Theme.smoke)
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }
}

struct IndexRow: View {
    let game: Game
    let download: DownloadQueueItem?
    let featured: Bool
    let inverted: Bool
    let commands: GameCommands
    let onHover: (Bool) -> Void
    let onSelect: () -> Void

    private var activeDownload: DownloadQueueItem? {
        guard let download, download.state != .done else { return nil }
        return download
    }

    private var titleColor: Color {
        if inverted { return Theme.black }
        return game.isInstalled || activeDownload != nil ? Theme.bone : Theme.ash
    }

    private var metaColor: Color { inverted ? Theme.black.opacity(0.62) : Theme.ash }

    var body: some View {
        HStack(spacing: 24) {
            HStack(spacing: 14) {
                if featured {
                    Rectangle()
                        .fill(inverted ? Theme.black : Theme.bone)
                        .frame(width: 3, height: 28)
                }
                Text(game.name)
                    .textStyle(.index, titleColor)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(game.sourceLabel).textStyle(.meta, metaColor).frame(width: 80, alignment: .leading)
            Text(game.playtimeFormatted ?? "").textStyle(.meta, metaColor).frame(width: 90, alignment: .trailing)
            Text(game.isInstalled && game.hasKnownSize ? game.sizeFormatted : "")
                .textStyle(.meta, metaColor)
                .frame(width: 80, alignment: .trailing)
            ZStack(alignment: .leading) { status }.frame(width: 150, alignment: .leading)
            ZStack(alignment: .trailing) { Color.clear; action }.frame(width: 100, height: 32)
        }
        .padding(.horizontal, 16)
        .frame(height: Space.row)
        .background(inverted ? Theme.bone : .clear)
        .overlay(alignment: .bottom) { Rule() }
        .contentShape(Rectangle())
        .onHover(perform: onHover)
        .onTapGesture(perform: onSelect)
        .contextMenu { GameMenuItems(game: game, commands: commands) }
        .animation(.easeOut(duration: 0.1), value: inverted)
    }

    @ViewBuilder private var status: some View {
        let ink = inverted ? Theme.black : Theme.bone
        if let item = activeDownload {
            VStack(alignment: .leading, spacing: 6) {
                Text(DownloadText.status(item).components(separatedBy: "   ").first ?? "")
                    .textStyle(.meta, item.isFailed ? Theme.alert : ink)
                    .lineLimit(1)
                if item.state == .downloading || item.state == .paused {
                    ProgressLine(value: item.state == .downloading ? item.progress : (item.progress ?? 0), height: 2, tint: ink)
                        .frame(width: 110)
                }
            }
        } else if game.isInstalled {
            HStack(spacing: 8) {
                Dot(color: ink)
                Text("Ready").textStyle(.meta, ink)
            }
        } else if game.source == .custom {
            HStack(spacing: 8) {
                Dot(color: Theme.warn)
                Text("File missing").textStyle(.meta, inverted ? Theme.black : Theme.warn)
            }
        } else {
            HStack(spacing: 8) {
                Dot(filled: false, color: metaColor)
                Text(game.isFamilyShared ? "Shared" : "Not installed").textStyle(.meta, metaColor)
            }
        }
    }

    @ViewBuilder private var action: some View {
        if inverted {
            if let item = activeDownload {
                HStack(spacing: 0) {
                    switch item.state {
                    case .downloading:
                        GlyphButton(symbol: "pause.fill", label: "Pause", tint: Theme.black) { commands.pause(item.id) }
                    case .paused:
                        GlyphButton(symbol: "play.fill", label: "Resume", tint: Theme.black) { commands.resume(item.id) }
                    case .failed:
                        GlyphButton(symbol: "arrow.clockwise", label: "Retry", tint: Theme.black) { commands.retry(item.id) }
                    case .queued, .done:
                        EmptyView()
                    }
                    GlyphButton(symbol: "xmark", label: "Cancel", tint: Theme.black) { commands.cancel(item.id) }
                }
            } else if game.isInstalled {
                rowAction(commands.playTitle(for: game), symbol: "play.fill") { commands.play(game) }
            } else if game.source == .custom {
                rowAction("Locate", symbol: "folder") { commands.locate(game) }
            } else {
                rowAction("Install", symbol: "arrow.down") { commands.install(game) }
            }
        }
    }

    private func rowAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10, weight: .bold))
                Text(title).font(Typo.font(14, .bold)).tracking(-0.2)
            }
            .foregroundStyle(Theme.black)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Theme.black, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
