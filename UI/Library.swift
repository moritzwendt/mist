import SwiftUI

struct LibraryPage: View {
    let scope: LibraryScope
    let games: [Game]
    let scopeTotal: Int
    @Binding var facet: LibraryFacet
    let facets: [LibraryFacet]
    @Binding var query: String
    @Binding var layout: LibraryLayout
    let needsSignIn: Bool
    let downloadStates: [String: DownloadQueueItem]
    let focusedID: String?
    let commands: GameCommands
    let onColumnsChange: (Int) -> Void
    let onOpenSettings: () -> Void
    let onAddApp: () -> Void

    @State private var contentWidth: CGFloat = 0

    private static let tileMinimum: CGFloat = 138
    private static let tileSpacing: CGFloat = 20

    var body: some View {
        VStack(spacing: 0) {
            header
            Hairline()
            if games.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                scroller
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: scope.title, count: scopeTotal) {
                HStack(spacing: 6) {
                    SearchField(text: $query, prompt: "Search", width: 210)
                    LayoutSwitch(layout: $layout)
                    IconButton(symbol: "plus", label: "Add App", action: onAddApp)
                }
            }
            if facets.count > 1 && scopeTotal > 0 {
                TabStrip(items: facets, selection: $facet, look: .pill, title: { $0.title })
            }
        }
        .padding(.horizontal, Theme.pagePadding)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    private var installed: [Game] { games.filter(\.isInstalled) }
    private var notInstalled: [Game] { games.filter { !$0.isInstalled } }
    private var wide: Bool { contentWidth > 760 }

    private var scroller: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if layout == .list {
                        GameListHeader(wide: wide)
                            .padding(.bottom, -18)
                    }
                    if !installed.isEmpty {
                        section("Installed", installed)
                    }
                    if !notInstalled.isEmpty {
                        section("Not installed", notInstalled)
                    }
                }
                .padding(.horizontal, Theme.pagePadding)
                .padding(.top, 22)
                .padding(.bottom, 36)
                .background(
                    GeometryReader { geo in
                        Color.clear.preference(key: LibraryWidthKey.self, value: geo.size.width - Theme.pagePadding * 2)
                    }
                )
            }
            .onPreferenceChange(LibraryWidthKey.self) { width in
                contentWidth = width
                let columns = Int((width + Self.tileSpacing) / (Self.tileMinimum + Self.tileSpacing))
                onColumnsChange(max(1, columns))
            }
            .onChange(of: focusedID) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    @ViewBuilder private func section(_ title: String, _ items: [Game]) -> some View {
        VStack(alignment: .leading, spacing: layout == .grid ? 16 : 8) {
            SectionLabel(title: title, count: items.count)
                .padding(.leading, layout == .list ? 10 : 0)
            if layout == .grid {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tileMinimum, maximum: 188), spacing: Self.tileSpacing, alignment: .top)],
                          alignment: .leading, spacing: 26) {
                    ForEach(items) { game in
                        GameTile(game: game, download: downloadStates[game.id],
                                 focused: focusedID == game.id, commands: commands)
                            .id(game.id)
                    }
                }
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(items) { game in
                        GameRow(game: game, download: downloadStates[game.id],
                                focused: focusedID == game.id, wide: wide, commands: commands)
                            .id(game.id)
                    }
                }
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        let needle = query.trimmingCharacters(in: .whitespaces)
        if scopeTotal == 0 {
            if scope == .custom {
                EmptyNote(title: "No apps added", actionTitle: "Add App…", action: onAddApp)
            } else if needsSignIn {
                EmptyNote(title: "No account connected", actionTitle: "Open Settings", action: onOpenSettings)
            } else if scope == .installed {
                EmptyNote(title: "Nothing installed yet")
            } else {
                EmptyNote(title: "No games yet")
            }
        } else if !needle.isEmpty {
            EmptyNote(title: "No results for \u{201C}\(needle)\u{201D}")
        } else {
            EmptyNote(title: "Nothing in this view")
        }
    }
}

private struct LibraryWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct LayoutSwitch: View {
    @Binding var layout: LibraryLayout

    var body: some View {
        HStack(spacing: 2) {
            segment(.grid, symbol: "square.grid.2x2", label: "Grid")
            segment(.list, symbol: "list.bullet", label: "List")
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
    }

    private func segment(_ value: LibraryLayout, symbol: String, label: String) -> some View {
        Button { layout = value } label: {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(layout == value ? Theme.text : Theme.textTertiary)
                .frame(width: 26, height: 22)
                .background(RoundedRectangle(cornerRadius: Theme.radiusTight + 1, style: .continuous).fill(layout == value ? Theme.pressed : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(label)
        .accessibilityLabel(label)
    }
}

struct GameStatusLine: View {
    let game: Game
    let download: DownloadQueueItem?
    var includeSize = true

    var body: some View {
        HStack(spacing: 6) {
            if let tone {
                StatusDot(color: tone)
            }
            Text(text)
                .font(Theme.font(11))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
    }

    private var text: String {
        if let download {
            switch download.state {
            case .queued: return "Queued"
            case .downloading:
                if let p = download.progress { return "Installing \(Int(p * 100))%" }
                return "Installing"
            case .paused: return "Paused"
            case .failed: return "Install failed"
            case .done: break
            }
        }
        if game.isInstalled {
            return includeSize && game.hasKnownSize ? "Installed · \(game.sizeFormatted)" : "Installed"
        }
        if game.source == .custom { return "File missing" }
        return game.isFamilyShared ? "Family shared" : "Not installed"
    }

    private var tone: Color? {
        if let download {
            if case .failed = download.state { return Theme.negative }
            if download.state != .done { return Theme.text }
        }
        if game.isInstalled { return Theme.positive }
        if game.source == .custom { return Theme.caution }
        return nil
    }
}

struct DownloadControls: View {
    let item: DownloadQueueItem
    let commands: GameCommands
    var dark = false

    var body: some View {
        HStack(spacing: 0) {
            switch item.state {
            case .downloading:
                IconButton(symbol: "pause.fill", label: "Pause", size: 24) { commands.pause(item.id) }
            case .paused:
                IconButton(symbol: "play.fill", label: "Resume", size: 24) { commands.resume(item.id) }
            case .failed:
                IconButton(symbol: "arrow.clockwise", label: "Retry", size: 24) { commands.retry(item.id) }
            case .queued, .done:
                EmptyView()
            }
            IconButton(symbol: "xmark", label: "Cancel", size: 24) { commands.cancel(item.id) }
        }
        .padding(dark ? 2 : 0)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(dark ? Color.black.opacity(0.82) : .clear))
    }
}

struct QuickAction: View {
    let game: Game
    let commands: GameCommands

    var body: some View {
        if game.isInstalled {
            Button { commands.play(game) } label: {
                Label(commands.playTitle(for: game), systemImage: "play.fill")
            }
            .buttonStyle(.action(.primary, compact: true))
        } else if game.source == .custom {
            Button("Locate…") { commands.locate(game) }
                .buttonStyle(.action(.secondary, compact: true))
        } else {
            Button { commands.install(game) } label: {
                Label("Install", systemImage: "arrow.down")
            }
            .buttonStyle(.action(.secondary, compact: true))
        }
    }
}

struct GameTile: View {
    let game: Game
    let download: DownloadQueueItem?
    let focused: Bool
    let commands: GameCommands
    @State private var hovering = false

    private var activeDownload: DownloadQueueItem? {
        guard let download, download.state != .done else { return nil }
        return download
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            poster
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(game.name)
                        .font(Theme.font(12.5, .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    if game.isNew {
                        Text("New")
                            .font(Theme.font(10, .semibold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                GameStatusLine(game: game, download: download)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { commands.open(game, .overview) }
        .onHover { hovering = $0 }
        .contextMenu { GameMenuItems(game: game, commands: commands) }
    }

    private var poster: some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay { CoverArt(game: game, monogramSize: 22) }
            .overlay { Color.black.opacity(hovering ? 0.3 : 0) }
            .overlay(alignment: .topLeading) { badges.padding(6) }
            .overlay(alignment: .bottomLeading) { overlayAction.padding(8) }
            .overlay(alignment: .bottom) {
                if let item = activeDownload, item.state == .downloading || item.state == .paused {
                    ProgressLine(value: item.state == .downloading ? item.progress : (item.progress ?? 0), height: 3)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                    .strokeBorder(focused ? Theme.text : hovering ? Theme.lineStrong : Theme.line, lineWidth: focused ? 2 : 1)
            )
            .animation(.easeOut(duration: 0.12), value: hovering)
    }

    @ViewBuilder private var overlayAction: some View {
        if let item = activeDownload {
            if hovering { DownloadControls(item: item, commands: commands, dark: true) }
        } else if hovering || focused {
            QuickAction(game: game, commands: commands)
        }
    }

    private var badges: some View {
        VStack(alignment: .leading, spacing: 4) {
            if game.isFamilyShared {
                Tag(text: "Shared")
            }
            if game.antiCheat != .none {
                Tag(text: game.antiCheat.rawValue, tone: game.hasLinuxEAC ? Theme.caution : Theme.negative)
            }
        }
    }
}

struct GameListHeader: View {
    let wide: Bool

    var body: some View {
        HStack(spacing: 14) {
            Color.clear.frame(width: 24, height: 1)
            column("Name").frame(maxWidth: .infinity, alignment: .leading)
            column("Status").frame(width: 130, alignment: .leading)
            column("Played").frame(width: 72, alignment: .trailing)
            if wide {
                column("Last played").frame(width: 96, alignment: .trailing)
            }
            column("Size").frame(width: 72, alignment: .trailing)
            Color.clear.frame(width: 92, height: 1)
        }
        .padding(.horizontal, 10)
    }

    private func column(_ title: String) -> some View {
        Text(title.uppercased())
            .font(Theme.font(10, .semibold))
            .tracking(0.8)
            .foregroundStyle(Theme.textTertiary)
    }
}

struct GameRow: View {
    let game: Game
    let download: DownloadQueueItem?
    let focused: Bool
    let wide: Bool
    let commands: GameCommands
    @State private var hovering = false

    private var activeDownload: DownloadQueueItem? {
        guard let download, download.state != .done else { return nil }
        return download
    }

    var body: some View {
        HStack(spacing: 14) {
            Color.clear
                .frame(width: 24, height: 36)
                .overlay { CoverArt(game: game, monogramSize: 9) }
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusTight, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusTight, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            VStack(alignment: .leading, spacing: 5) {
                Text(game.name)
                    .font(Theme.font(12.5, .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                if let item = activeDownload, item.state == .downloading || item.state == .paused {
                    ProgressLine(value: item.state == .downloading ? item.progress : (item.progress ?? 0), height: 2)
                        .frame(maxWidth: 220)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            GameStatusLine(game: game, download: download, includeSize: false)
                .frame(width: 130, alignment: .leading)
            Text(game.playtimeFormatted ?? "")
                .font(Theme.digits(11.5))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 72, alignment: .trailing)
            if wide {
                Text(game.lastPlayedFormatted ?? "")
                    .font(Theme.font(11.5))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 96, alignment: .trailing)
            }
            Text(game.isInstalled && game.hasKnownSize ? game.sizeFormatted : "")
                .font(Theme.digits(11.5))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 72, alignment: .trailing)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                if let item = activeDownload {
                    DownloadControls(item: item, commands: commands)
                } else if hovering || focused {
                    QuickAction(game: game, commands: commands)
                }
            }
            .frame(width: 92)
        }
        .padding(.horizontal, 10)
        .frame(height: 50)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(hovering ? Theme.raised : .clear))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(focused ? Theme.text : .clear, lineWidth: 1))
        .overlay(alignment: .bottom) {
            if !hovering && !focused { Hairline().padding(.horizontal, 10) }
        }
        .contentShape(Rectangle())
        .onTapGesture { commands.open(game, .overview) }
        .onHover { hovering = $0 }
        .contextMenu { GameMenuItems(game: game, commands: commands) }
    }
}
