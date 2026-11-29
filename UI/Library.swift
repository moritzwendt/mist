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

    @State private var width: CGFloat = 0

    private static let tileMinimum: CGFloat = 152
    private static let tileGap: CGFloat = 24

    var body: some View {
        Group {
            if layout == .list && !games.isEmpty {
                tableLayout
            } else {
                gridLayout
            }
        }
        .background(Theme.canvas)
        .navigationTitle(scope.title)
        .searchable(text: $query, placement: .toolbar, prompt: "Search library")
        .toolbar { toolbar }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            if facets.count > 1 && scopeTotal > 0 {
                Picker("Filter", selection: $facet) {
                    ForEach(facets, id: \.self) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Picker("View", selection: $layout) {
                Label("Grid", systemImage: "square.grid.2x2").labelStyle(.iconOnly).tag(LibraryLayout.grid)
                Label("List", systemImage: "list.bullet").labelStyle(.iconOnly).tag(LibraryLayout.list)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("Change view")
        }
        ToolbarItem(placement: .primaryAction) {
            Button(action: onAddApp) {
                Label("Add App", systemImage: "plus")
            }
            .help("Add App")
        }
    }

    private var installed: [Game] { games.filter(\.isInstalled) }
    private var notInstalled: [Game] { games.filter { !$0.isInstalled } }

    private var gridLayout: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.section) {
                    PageTitle(eyebrow: "Library", title: scope.title, count: scopeTotal)
                    if games.isEmpty {
                        emptyState.padding(.top, Space.huge)
                    } else {
                        if !installed.isEmpty { section("Installed", installed) }
                        if !notInstalled.isEmpty { section("Not installed", notInstalled) }
                    }
                }
                .padding(.horizontal, Space.page)
                .padding(.top, Space.xl)
                .padding(.bottom, Space.capsuleClearance)
                .readWidth(into: $width)
            }
            .onChange(of: width) { _, value in
                let content = value - Space.page * 2
                onColumnsChange(max(1, Int((content + Self.tileGap) / (Self.tileMinimum + Self.tileGap))))
            }
            .onChange(of: focusedID) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func section(_ title: String, _ items: [Game]) -> some View {
        VStack(alignment: .leading, spacing: Space.l) {
            SectionRule(title: title, count: items.count)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tileMinimum, maximum: 196), spacing: Self.tileGap, alignment: .top)],
                      alignment: .leading, spacing: 36) {
                ForEach(items) { game in
                    CoverTile(game: game, download: downloadStates[game.id],
                              focused: focusedID == game.id, commands: commands)
                        .id(game.id)
                }
            }
        }
    }

    private var tableLayout: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            PageTitle(eyebrow: "Library", title: scope.title, count: scopeTotal)
                .padding(.horizontal, Space.page)
                .padding(.top, Space.xl)
            LibraryTable(games: games, downloadStates: downloadStates, commands: commands)
        }
    }

    @ViewBuilder private var emptyState: some View {
        let needle = query.trimmingCharacters(in: .whitespaces)
        if scopeTotal == 0 {
            if scope == .custom {
                EmptyState(title: "No apps added", message: "Add any Windows program to launch it from Mist.") {
                    PrimaryButton(title: "Add App…", symbol: "plus", action: onAddApp)
                }
            } else if needsSignIn {
                EmptyState(title: "No account connected", message: "Connect Steam or Epic to see your games.") {
                    PrimaryButton(title: "Open Settings", action: onOpenSettings)
                }
            } else if scope == .installed {
                EmptyState(title: "Nothing installed yet")
            } else {
                EmptyState(title: "No games yet")
            }
        } else if !needle.isEmpty {
            EmptyState(title: "No results for \u{201C}\(needle)\u{201D}")
        } else {
            EmptyState(title: "Nothing matches this filter")
        }
    }
}

struct StatusLine: View {
    let game: Game
    let download: DownloadQueueItem?
    var compact = false

    var body: some View {
        HStack(spacing: 6) {
            if let tone {
                StatusDot(color: tone, size: 5)
            }
            Text(text)
                .textStyle(.data, Theme.textTertiary)
                .lineLimit(1)
        }
    }

    private var text: String {
        if let download {
            switch download.state {
            case .queued: return "Queued"
            case .downloading: return download.progress.map { "Installing \(Format.percent($0))" } ?? "Installing"
            case .paused: return download.progress.map { "Paused \(Format.percent($0))" } ?? "Paused"
            case .failed: return "Install failed"
            case .done: break
            }
        }
        if game.isInstalled {
            if compact { return "Installed" }
            let parts = [game.hasKnownSize ? game.sizeFormatted : nil, game.playtimeFormatted].compactMap { $0 }
            return parts.isEmpty ? "Installed" : parts.joined(separator: " · ")
        }
        if game.source == .custom { return "File missing" }
        return game.isFamilyShared ? "Family shared" : "Not installed"
    }

    private var tone: Color? {
        if let download, download.state != .done {
            return download.isFailed ? Theme.negative : Theme.signal
        }
        if game.isInstalled { return Theme.positive }
        if game.source == .custom { return Theme.caution }
        return nil
    }
}

struct CoverTile: View {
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
        VStack(alignment: .leading, spacing: 10) {
            poster
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(game.name)
                        .textStyle(.headline)
                        .lineLimit(1)
                    if game.isNew {
                        StatusDot(color: Theme.signal, size: 5)
                            .help("New in your library")
                    }
                }
                StatusLine(game: game, download: download)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { commands.open(game, .overview) }
        .onHover { hovering = $0 }
        .contextMenu { GameMenuItems(game: game, commands: commands) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var poster: some View {
        Color.clear
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .overlay { CoverArt(game: game, monogramSize: 24) }
            .overlay(alignment: .topLeading) { badges.padding(Space.s) }
            .overlay(alignment: .bottom) {
                if let item = activeDownload, item.state == .downloading || item.state == .paused {
                    ProgressBar(value: item.state == .downloading ? item.progress : (item.progress ?? 0), height: 3)
                        .padding(.horizontal, Space.s)
                        .padding(.bottom, Space.s)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.media, style: .continuous)
                    .strokeBorder(focused ? Theme.signal : hovering ? Theme.lineStrong : Theme.line, lineWidth: focused ? 2 : 1)
            )
            .overlay(alignment: .bottomTrailing) {
                if hovering || focused {
                    FloatingAction(game: game, download: activeDownload, commands: commands)
                        .padding(10)
                        .padding(.bottom, activeDownload == nil ? 0 : 10)
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.15), value: hovering)
    }

    private var badges: some View {
        VStack(alignment: .leading, spacing: 4) {
            if game.isFamilyShared { Tag(text: "Shared") }
            if game.antiCheat != .none {
                Tag(text: game.antiCheat.rawValue, color: game.hasLinuxEAC ? Theme.caution : Theme.negative)
            }
        }
    }
}

struct FloatingAction: View {
    let game: Game
    let download: DownloadQueueItem?
    let commands: GameCommands

    var body: some View {
        if let download {
            GlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    switch download.state {
                    case .downloading:
                        orb("pause.fill", "Pause") { commands.pause(download.id) }
                    case .paused:
                        orb("play.fill", "Resume") { commands.resume(download.id) }
                    case .failed:
                        orb("arrow.clockwise", "Retry") { commands.retry(download.id) }
                    case .queued, .done:
                        EmptyView()
                    }
                    orb("xmark", "Cancel") { commands.cancel(download.id) }
                }
            }
        } else if game.isInstalled {
            orb("play.fill", commands.playTitle(for: game), signal: true) { commands.play(game) }
        } else if game.source == .custom {
            orb("folder", "Locate") { commands.locate(game) }
        } else {
            orb("arrow.down", "Install") { commands.install(game) }
        }
    }

    private func orb(_ symbol: String, _ label: String, signal: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(signal ? Color.black : Theme.text)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassSurface(in: Circle(), interactive: true, tint: signal ? Theme.signal : nil)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct LibraryTable: View {
    let games: [Game]
    let downloadStates: [String: DownloadQueueItem]
    let commands: GameCommands

    @State private var selection = Set<String>()
    @State private var order: [KeyPathComparator<Game>] = [
        KeyPathComparator(\Game.statusRank),
        KeyPathComparator(\Game.name),
    ]

    private var rows: [Game] { games.sorted(using: order) }

    var body: some View {
        Table(rows, selection: $selection, sortOrder: $order) {
            TableColumn("Name", value: \.name) { game in
                HStack(spacing: Space.m) {
                    MediaFrame(radius: Radius.tag) {
                        CoverArt(game: game, monogramSize: 8)
                    }
                    .frame(width: 24, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(game.name).textStyle(.headline).lineLimit(1)
                        if game.isFamilyShared || game.antiCheat != .none {
                            Text([game.isFamilyShared ? "Family shared" : nil,
                                  game.antiCheat != .none ? game.antiCheat.rawValue : nil]
                                .compactMap { $0 }.joined(separator: " · "))
                                .textStyle(.data, Theme.textTertiary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .width(min: 240, ideal: 360)

            TableColumn("Status", value: \.statusRank) { game in
                StatusLine(game: game, download: downloadStates[game.id], compact: true)
            }
            .width(min: 120, ideal: 150)

            TableColumn("Played", value: \.playtimeMinutes) { game in
                Text(game.playtimeFormatted ?? "").textStyle(.data, Theme.textSecondary)
            }
            .width(min: 70, ideal: 90)

            TableColumn("Last Played", value: \.lastPlayedRank) { game in
                Text(game.lastPlayedFormatted ?? "").textStyle(.data, Theme.textSecondary)
            }
            .width(min: 90, ideal: 110)

            TableColumn("Size", value: \.sizeBytes) { game in
                Text(game.isInstalled && game.hasKnownSize ? game.sizeFormatted : "").textStyle(.data, Theme.textSecondary)
            }
            .width(min: 70, ideal: 90)
        }
        .tableStyle(.inset)
        .alternatingRowBackgrounds(.disabled)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: String.self) { ids in
            if let id = ids.first, let game = games.first(where: { $0.id == id }) {
                GameMenuItems(game: game, commands: commands)
            }
        } primaryAction: { ids in
            if let id = ids.first, let game = games.first(where: { $0.id == id }) {
                commands.open(game, .overview)
            }
        }
    }
}

struct PrimaryButton: View {
    let title: String
    var symbol: String? = nil
    var large = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol {
                    Label(title, systemImage: symbol)
                } else {
                    Text(title)
                }
            }
            .font(.system(size: large ? 14 : 13, weight: .semibold))
            .foregroundStyle(Color.black)
            .padding(.horizontal, large ? Space.s : Space.xs)
        }
        .glassButton(prominent: true)
        .tint(Theme.signal)
        .controlSize(large ? .extraLarge : .large)
        .buttonBorderShape(.roundedRectangle(radius: Radius.control))
    }
}

struct SecondaryButton: View {
    let title: String
    var symbol: String? = nil
    var large = false
    var role: ButtonRole? = nil
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            Group {
                if let symbol {
                    Label(title, systemImage: symbol)
                } else {
                    Text(title)
                }
            }
            .font(.system(size: large ? 14 : 13, weight: .medium))
            .foregroundStyle(role == .destructive ? Theme.negative : Theme.text)
            .padding(.horizontal, large ? Space.s : Space.xs)
        }
        .glassButton()
        .controlSize(large ? .extraLarge : .large)
        .buttonBorderShape(.roundedRectangle(radius: Radius.control))
    }
}
