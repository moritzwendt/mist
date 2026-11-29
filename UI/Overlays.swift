import SwiftUI
import AppKit
import WebKit

struct OnboardingView: View {
    @ObservedObject var setup: SetupManager
    @ObservedObject var steamAuth: SteamAuthManager
    @ObservedObject var processManager: ProcessManager
    let onFinish: () -> Void

    @State private var connectingEpic = false

    private var engineReady: Bool { setup.isComplete && !setup.isWorking }
    private var anyAccount: Bool { steamAuth.isLoggedIn || processManager.epicLoggedIn }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.section) {
                header
                if engineReady { accounts } else { engine }
            }
            .frame(width: 540, alignment: .leading)
            .padding(.top, 96)
            .padding(.bottom, Space.huge)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas)
        .ignoresSafeArea(.container, edges: .top)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            HStack(spacing: Space.s) {
                step(1, "Engine", active: !engineReady, done: engineReady)
                step(2, "Accounts", active: engineReady, done: false)
            }
            Text(engineReady ? "Connect your games" : "Set up Mist")
                .textStyle(.display)
        }
    }

    private func step(_ number: Int, _ title: String, active: Bool, done: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Capsule()
                .fill(active || done ? Theme.signal : Theme.lineStrong)
                .frame(height: 2)
            Text(String(format: "%02d  %@", number, title))
                .textStyle(.eyebrow, active || done ? Theme.text : Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var engine: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            Text("Mist runs Windows games through Wine. The engine is downloaded once and takes about 200 MB.")
                .textStyle(.body, Theme.textSecondary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            if setup.isWorking {
                VStack(alignment: .leading, spacing: Space.s) {
                    ProgressBar(value: setup.downloadProgress, height: 3)
                    HStack {
                        Text(setup.statusText).textStyle(.data, Theme.textSecondary).lineLimit(1)
                        Spacer()
                        if let progress = setup.downloadProgress {
                            Text(Format.percent(progress)).textStyle(.data, Theme.textSecondary)
                        }
                    }
                }
            } else {
                if let error = setup.errorText {
                    Text(error)
                        .textStyle(.callout, Theme.negative)
                        .fixedSize(horizontal: false, vertical: true)
                }
                PrimaryButton(title: setup.errorText == nil ? "Download Engine" : "Try Again",
                              symbol: "arrow.down", large: true) {
                    setup.runFullSetup()
                }
            }
        }
    }

    private var accounts: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.l) {
                SectionRule(title: "Steam")
                if steamAuth.isLoggedIn {
                    ConnectedLine(name: steamAuth.accountName)
                } else {
                    SteamSignInPanel(auth: steamAuth)
                }
            }
            VStack(alignment: .leading, spacing: Space.l) {
                SectionRule(title: "Epic")
                if processManager.epicLoggedIn {
                    ConnectedLine(name: processManager.epicUsername)
                } else if connectingEpic {
                    EpicSignInPanel(processManager: processManager)
                } else {
                    SecondaryButton(title: "Connect Epic", action: { connectingEpic = true })
                }
            }
            HStack(spacing: Space.m) {
                if anyAccount {
                    PrimaryButton(title: "Continue", large: true, action: onFinish)
                } else {
                    SecondaryButton(title: "Skip for Now", large: true, action: onFinish)
                }
            }
            .padding(.top, Space.l)
        }
    }
}

private struct ConnectedLine: View {
    let name: String

    var body: some View {
        HStack(spacing: Space.s) {
            StatusDot(color: Theme.positive)
            Text(name).textStyle(.headline)
            Text("Connected").textStyle(.data, Theme.textTertiary)
        }
    }
}

struct SessionView: View {
    @ObservedObject var processManager: ProcessManager
    let rendererLabel: (Game) -> String
    let onMinimize: () -> Void
    @State private var showLog = false

    private var syncedAchievements: Int {
        processManager.outputLog.components(separatedBy: "\n").filter { $0.hasPrefix("  ✓ ") }.count
    }

    var body: some View {
        ZStack {
            Theme.canvas
            if let game = processManager.currentGame {
                Color.clear
                    .overlay {
                        RemoteImage(urls: game.heroCandidates) { CoverArt(game: game).blur(radius: 60) }
                            .opacity(0.32)
                    }
                    .clipped()
                    .extendsUnderSidebar()
            }
            LinearGradient(colors: [.black.opacity(0.4), .black.opacity(0.2), .black], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 0) {
                Spacer(minLength: Space.huge)
                if processManager.isRunning { running } else { ended }
                Spacer(minLength: Space.huge)
                log
            }
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    private var running: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = processManager.launchedAt.map { context.date.timeIntervalSince($0) } ?? 0
            VStack(spacing: Space.l) {
                HStack(spacing: Space.s) {
                    StatusDot(color: Theme.positive)
                    Eyebrow(text: elapsed < 2.5 ? "Launching" : "Running", color: Theme.textSecondary)
                }
                Text(processManager.currentGame?.name ?? "Game")
                    .textStyle(.display)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Text(Format.clock(elapsed)).textStyle(.timer, Theme.textSecondary)
                if let game = processManager.currentGame {
                    Text(rendererLabel(game)).textStyle(.data, Theme.textTertiary)
                }
                GlassGroup(spacing: Space.s) {
                    HStack(spacing: Space.s) {
                        SecondaryButton(title: "Stop", symbol: "stop.fill", large: true, role: .destructive) {
                            processManager.stop()
                        }
                        SecondaryButton(title: "Back to Library", symbol: "arrow.down.right.and.arrow.up.left", large: true, action: onMinimize)
                    }
                }
                .padding(.top, Space.l)
            }
            .padding(.horizontal, Space.page)
        }
    }

    private var ended: some View {
        let duration = (processManager.endedAt ?? Date()).timeIntervalSince(processManager.launchedAt ?? Date())
        var summary = "Played \(Format.clock(duration))"
        if syncedAchievements > 0 {
            summary += "  ·  \(syncedAchievements) achievement\(syncedAchievements == 1 ? "" : "s") synced"
        }
        return VStack(spacing: Space.l) {
            Eyebrow(text: "Session ended", color: Theme.textSecondary)
            Text(processManager.currentGame?.name ?? "Game")
                .textStyle(.display)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            Text(summary).textStyle(.data, Theme.textSecondary)
            PrimaryButton(title: "Done", large: true, action: onMinimize)
                .padding(.top, Space.l)
        }
        .padding(.horizontal, Space.page)
    }

    private var log: some View {
        VStack(spacing: 0) {
            Hairline()
            Button {
                withAnimation(.easeOut(duration: 0.18)) { showLog.toggle() }
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(showLog ? 90 : 0))
                    Eyebrow(text: "Log", color: Theme.textSecondary)
                    Spacer()
                }
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Space.page)
                .frame(height: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showLog {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(processManager.outputLog.isEmpty ? "Starting" : processManager.outputLog)
                            .textStyle(.data, Theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(.horizontal, Space.page)
                            .padding(.vertical, Space.m)
                            .id("end")
                    }
                    .frame(height: 240)
                    .background(Theme.panel)
                    .onChange(of: processManager.outputLog) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                }
            }
        }
        .background(Color.black.opacity(0.6))
    }
}

struct CommandPalette: View {
    let games: [Game]
    let onSelectGame: (Game) -> Void
    let onSelectStore: (String) -> Void
    let onClose: () -> Void

    @State private var query = ""
    @State private var storeResults: [StoreSearchResult] = []
    @State private var searching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var cursor = 0
    @FocusState private var focused: Bool

    private enum Hit {
        case game(Game)
        case store(StoreSearchResult)
    }

    private var needle: String { query.trimmingCharacters(in: .whitespaces) }

    private var libraryHits: [Game] {
        guard !needle.isEmpty else { return [] }
        return Array(games.filter { $0.name.localizedCaseInsensitiveContains(needle) }.prefix(6))
    }

    private var storeHits: [StoreSearchResult] { Array(storeResults.prefix(6)) }

    private var hits: [Hit] { libraryHits.map { Hit.game($0) } + storeHits.map { Hit.store($0) } }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture(perform: onClose)
            panel
                .padding(.top, 110)
        }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.m) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                TextField("", text: $query, prompt: Text("Search your library and Steam").foregroundColor(Theme.textTertiary))
                    .textFieldStyle(.plain)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(Theme.text)
                    .focused($focused)
                if searching { Spinner() }
                Text("esc").textStyle(.data, Theme.textQuaternary)
            }
            .padding(.horizontal, Space.l + 2)
            .frame(height: 58)
            if !needle.isEmpty {
                Hairline(color: Theme.lineStrong)
                results
            }
        }
        .frame(width: 640)
        .glassSurface(in: RoundedRectangle(cornerRadius: Radius.floating, style: .continuous), tint: Color.black.opacity(0.45))
        .shadow(color: .black.opacity(0.5), radius: 40, y: 20)
        .onAppear { focused = true }
        .onChange(of: query) { _, value in
            cursor = 0
            searchTask?.cancel()
            searchTask = Task { await search(value) }
        }
        .onKeyPress(.downArrow) {
            guard !hits.isEmpty else { return .ignored }
            cursor = min(cursor + 1, hits.count - 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            guard !hits.isEmpty else { return .ignored }
            cursor = max(cursor - 1, 0)
            return .handled
        }
        .onKeyPress(.return) {
            guard hits.indices.contains(cursor) else { return .ignored }
            activate(hits[cursor])
            return .handled
        }
        .onKeyPress(.escape) {
            onClose()
            return .handled
        }
    }

    @ViewBuilder private var results: some View {
        if hits.isEmpty && !searching {
            Text("No results")
                .textStyle(.callout, Theme.textTertiary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Space.xl)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    if !libraryHits.isEmpty {
                        group("Library") {
                            ForEach(Array(libraryHits.enumerated()), id: \.element.id) { index, game in
                                PaletteRow(title: game.name, detail: game.isInstalled ? "Installed" : game.sourceLabel,
                                           highlighted: index == cursor) { activate(.game(game)) }
                            }
                        }
                    }
                    if !storeHits.isEmpty {
                        group("Steam Store") {
                            ForEach(Array(storeHits.enumerated()), id: \.element.id) { index, item in
                                PaletteRow(title: item.name, detail: item.priceLabel,
                                           highlighted: libraryHits.count + index == cursor) { activate(.store(item)) }
                            }
                        }
                    }
                }
                .padding(Space.s)
            }
            .frame(maxHeight: 380)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func group<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Eyebrow(text: title)
                .padding(.horizontal, Space.m)
                .padding(.vertical, 6)
            rows()
        }
    }

    private func activate(_ hit: Hit) {
        switch hit {
        case .game(let game): onSelectGame(game)
        case .store(let item): onSelectStore(item.appid)
        }
        onClose()
    }

    private func search(_ text: String) async {
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard !Task.isCancelled else { return }
        let value = text.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else {
            await MainActor.run {
                storeResults = []
                searching = false
            }
            return
        }
        await MainActor.run { searching = true }
        let found = (try? await SteamLibraryService.searchStore(query: value)) ?? []
        guard !Task.isCancelled else { return }
        await MainActor.run {
            storeResults = found
            searching = false
        }
    }
}

private struct PaletteRow: View {
    let title: String
    let detail: String
    let highlighted: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                Text(title).textStyle(.body).lineLimit(1)
                Spacer(minLength: Space.m)
                Text(detail).textStyle(.data, Theme.textTertiary)
            }
            .padding(.horizontal, Space.m)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .fill(Color.white.opacity(highlighted ? 0.12 : hovering ? 0.06 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

final class BrowserState: ObservableObject {
    @Published var title = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var loading = false
    weak var view: WKWebView?
}

struct WebSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @StateObject private var browser = BrowserState()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                GlassGroup(spacing: 4) {
                    HStack(spacing: 4) {
                        GlyphButton(symbol: "chevron.left", label: "Back") { browser.view?.goBack() }
                            .disabled(!browser.canGoBack)
                        GlyphButton(symbol: "chevron.right", label: "Forward") { browser.view?.goForward() }
                            .disabled(!browser.canGoForward)
                        GlyphButton(symbol: "arrow.clockwise", label: "Reload") { browser.view?.reload() }
                    }
                }
                Text(browser.title.isEmpty ? (url.host ?? "") : browser.title)
                    .textStyle(.callout, Theme.textSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                if browser.loading { Spinner() }
                GlyphButton(symbol: "safari", label: "Open in Browser") {
                    NSWorkspace.shared.open(browser.view?.url ?? url)
                }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, Space.m)
            .frame(height: 48)
            Hairline()
            WebViewBridge(url: url, state: browser)
        }
        .frame(width: 1040, height: 720)
        .background(Theme.canvas)
    }
}

struct WebViewBridge: NSViewRepresentable {
    let url: URL
    let state: BrowserState

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView()
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: url))
        state.view = view
        return view
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(state: state) }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let state: BrowserState

        init(state: BrowserState) { self.state = state }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            state.loading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            state.loading = false
            state.title = webView.title ?? ""
            state.canGoBack = webView.canGoBack
            state.canGoForward = webView.canGoForward
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            state.loading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            state.loading = false
        }
    }
}

struct NameAppSheet: View {
    let pick: ExecutablePick
    let onSave: (String) -> Void
    let onCancel: () -> Void
    @State private var name: String

    init(pick: ExecutablePick, onSave: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.pick = pick
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: pick.suggestedName)
    }

    private var relocating: Bool { pick.relocatingID != nil }
    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    if !relocating {
                        TextField("Name", text: $name)
                            .onSubmit(save)
                    }
                    LabeledContent("File") {
                        Text(pick.path)
                            .textStyle(.data, Theme.textSecondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                } header: {
                    Text(relocating ? "Update Location" : "Add App")
                        .textStyle(.heading)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            HStack(spacing: Space.s) {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(relocating ? "Update" : "Add", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!relocating && trimmedName.isEmpty)
            }
            .padding(.horizontal, Space.xl)
            .padding(.bottom, Space.xl)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.panel)
    }

    private func save() {
        guard relocating || !trimmedName.isEmpty else { return }
        onSave(relocating ? pick.suggestedName : trimmedName)
    }
}
