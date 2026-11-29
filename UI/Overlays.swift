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
            VStack(alignment: .leading, spacing: 56) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Mist").textStyle(.stage)
                    Text(engineReady ? "Connect the stores you play on." : "Windows games on your Mac. One setup step first.")
                        .textStyle(.heading, Theme.ash)
                }
                VStack(alignment: .leading, spacing: 0) {
                    StepLine(number: 1, title: "Engine", state: engineReady ? "Ready" : (setup.isWorking ? "Downloading" : "About 200 MB"),
                             done: engineReady, active: !engineReady)
                    if !engineReady { engine.padding(.vertical, 28) }
                    StepLine(number: 2, title: "Accounts", state: anyAccount ? "Connected" : "Steam or Epic",
                             done: anyAccount, active: engineReady)
                    if engineReady { accounts.padding(.vertical, 28) }
                }
            }
            .frame(maxWidth: 860, alignment: .leading)
            .padding(.horizontal, 72)
            .padding(.top, 110)
            .padding(.bottom, 80)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.black)
        .overlay(alignment: .top) { WindowDragArea().frame(height: 32) }
    }

    private var engine: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Mist runs Windows games through Wine. The engine is downloaded once.")
                .textStyle(.body, Theme.ash)
            if setup.isWorking {
                VStack(alignment: .leading, spacing: 10) {
                    ProgressLine(value: setup.downloadProgress, height: 3)
                    HStack {
                        Text(setup.statusText).textStyle(.meta, Theme.ash).lineLimit(1)
                        Spacer()
                        if let progress = setup.downloadProgress {
                            Text(Format.percent(progress)).textStyle(.meta, Theme.bone)
                        }
                    }
                }
                .frame(maxWidth: 560)
            } else {
                if let error = setup.errorText {
                    Text(error).textStyle(.meta, Theme.alert).fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    setup.runFullSetup()
                } label: {
                    Label(setup.errorText == nil ? "Download engine" : "Try again", systemImage: "arrow.down")
                }
                .buttonStyle(.solidLarge)
            }
        }
    }

    private var accounts: some View {
        VStack(alignment: .leading, spacing: 36) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Steam").textStyle(.heading)
                if steamAuth.isLoggedIn {
                    Text("Connected as \(steamAuth.accountName)").textStyle(.body, Theme.ash)
                } else {
                    SteamSignInPanel(auth: steamAuth)
                }
            }
            VStack(alignment: .leading, spacing: 16) {
                Text("Epic").textStyle(.heading)
                if processManager.epicLoggedIn {
                    Text("Connected as \(processManager.epicUsername)").textStyle(.body, Theme.ash)
                } else if connectingEpic {
                    EpicSignInPanel(processManager: processManager)
                } else {
                    Button("Connect Epic") { connectingEpic = true }.buttonStyle(.outline)
                }
            }
            Button(anyAccount ? "Continue" : "Skip for now", action: onFinish)
                .buttonStyle(MistButtonStyle(look: anyAccount ? .solid : .outline, large: true))
        }
    }
}

private struct StepLine: View {
    let number: Int
    let title: String
    let state: String
    let done: Bool
    let active: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                Text("\(number)").textStyle(.meta, Theme.smoke).frame(width: 20, alignment: .leading)
                Text(title).textStyle(.index, active || done ? Theme.bone : Theme.smoke)
                Spacer()
                HStack(spacing: 8) {
                    Dot(filled: done, color: done ? Theme.bone : Theme.ash)
                    Text(state).textStyle(.meta, Theme.ash)
                }
            }
            .frame(height: Space.row)
            Rule(color: Theme.ruleStrong)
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
        ZStack(alignment: .bottomLeading) {
            Theme.black
            if let game = processManager.currentGame {
                Color.clear
                    .overlay {
                        RemoteImage(urls: game.heroCandidates) { CoverArt(game: game).blur(radius: 70) }
                            .opacity(0.38)
                    }
                    .clipped()
            }
            LinearGradient(stops: [
                .init(color: .black.opacity(0.9), location: 0),
                .init(color: .black.opacity(0.4), location: 0.5),
                .init(color: .black.opacity(0.2), location: 1),
            ], startPoint: .leading, endPoint: .trailing)
            LinearGradient(colors: [.clear, .black], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                switch processManager.phase {
                case .preparing: live(starting: true)
                case .running: live(starting: false)
                case .failed(let message): failed(message)
                case .ended: ended
                case .idle: EmptyView()
                }
                log.padding(.top, 48)
            }
            .padding(.horizontal, Space.page)
            .padding(.bottom, 36)
        }
    }

    private func live(starting: Bool) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = processManager.launchedAt.map { context.date.timeIntervalSince($0) } ?? 0
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Dot()
                    Text(starting ? "Starting" : "Playing now").textStyle(.meta, Theme.bone.opacity(0.8))
                }
                Text(processManager.currentGame?.name ?? "Game")
                    .textStyle(.stage)
                    .lineLimit(2)
                    .minimumScaleFactor(0.45)
                    .padding(.top, 12)
                if !starting {
                    Text(Format.clock(elapsed))
                        .textStyle(.timer, Theme.bone.opacity(0.9))
                        .padding(.top, 4)
                }
                if let game = processManager.currentGame {
                    Text(rendererLabel(game)).textStyle(.meta, Theme.ash).padding(.top, 6)
                }
                HStack(spacing: 10) {
                    Button { processManager.stop() } label: {
                        Label("Stop", systemImage: "stop.fill")
                    }
                    .buttonStyle(.solidLarge)
                    Button("Back to library", action: onMinimize).buttonStyle(.outlineLarge)
                }
                .padding(.top, 30)
            }
        }
    }

    private func failed(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Couldn't start").textStyle(.meta, Theme.alert)
            Text(processManager.currentGame?.name ?? "Game")
                .textStyle(.stage)
                .lineLimit(2)
                .minimumScaleFactor(0.45)
                .padding(.top, 12)
            Text(message)
                .textStyle(.heading, Theme.ash)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.top, 10)
            Button("Done", action: onMinimize)
                .buttonStyle(.solidLarge)
                .padding(.top, 30)
        }
    }

    private var ended: some View {
        let duration = (processManager.endedAt ?? Date()).timeIntervalSince(processManager.launchedAt ?? Date())
        var summary = "Played for \(Format.clock(duration))"
        if syncedAchievements > 0 {
            summary += ", \(syncedAchievements) achievement\(syncedAchievements == 1 ? "" : "s") synced"
        }
        return VStack(alignment: .leading, spacing: 0) {
            Text("Session ended").textStyle(.meta, Theme.ash)
            Text(processManager.currentGame?.name ?? "Game")
                .textStyle(.stage)
                .lineLimit(2)
                .minimumScaleFactor(0.45)
                .padding(.top, 12)
            Text(summary).textStyle(.heading, Theme.ash).padding(.top, 10)
            Button("Done", action: onMinimize)
                .buttonStyle(.solidLarge)
                .padding(.top, 30)
        }
    }

    private var log: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rule(color: Theme.ruleStrong)
            Button {
                withAnimation(.easeOut(duration: 0.18)) { showLog.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(showLog ? "Hide log" : "Show log").textStyle(.meta, Theme.ash)
                    Spacer()
                }
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showLog {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(processManager.outputLog.isEmpty ? "Starting" : processManager.outputLog)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.ash)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(.vertical, 10)
                            .id("end")
                    }
                    .frame(height: 200)
                    .onChange(of: processManager.outputLog) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                }
            }
        }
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
        return Array(games.filter { $0.name.localizedCaseInsensitiveContains(needle) }.prefix(5))
    }

    private var storeHits: [StoreSearchResult] { Array(storeResults.prefix(5)) }

    private var hits: [Hit] { libraryHits.map { Hit.game($0) } + storeHits.map { Hit.store($0) } }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .onTapGesture(perform: onClose)
            panel.padding(.top, 120)
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("", text: $query, prompt: Text("Find a game").foregroundColor(Theme.smoke))
                .textFieldStyle(.plain)
                .font(Typo.font(34, .medium))
                .tracking(-1.2)
                .foregroundStyle(Theme.bone)
                .focused($focused)
                .padding(.horizontal, 24)
                .frame(height: 76)
            if !needle.isEmpty {
                Rule(color: Theme.ruleStrong)
                results
            }
        }
        .frame(width: 700)
        .glassSurface(in: RoundedRectangle(cornerRadius: Radius.floating, style: .continuous))
        .shadow(color: .black.opacity(0.6), radius: 50, y: 24)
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
            Text("No matches").textStyle(.body, Theme.ash).padding(24)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if !libraryHits.isEmpty {
                    group("In your library")
                    ForEach(Array(libraryHits.enumerated()), id: \.element.id) { index, game in
                        PaletteRow(title: game.name, detail: game.isInstalled ? "Ready" : game.sourceLabel,
                                   highlighted: index == cursor) { activate(.game(game)) }
                    }
                }
                if !storeHits.isEmpty {
                    group("On Steam")
                    ForEach(Array(storeHits.enumerated()), id: \.element.id) { index, item in
                        PaletteRow(title: item.name, detail: item.priceLabel,
                                   highlighted: libraryHits.count + index == cursor) { activate(.store(item)) }
                    }
                }
                if searching && storeHits.isEmpty {
                    HStack(spacing: 8) {
                        Spinner()
                        Text("Searching Steam").textStyle(.meta, Theme.ash)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                }
            }
            .padding(.bottom, 10)
        }
    }

    private func group(_ title: String) -> some View {
        Text(title)
            .textStyle(.label, Theme.ash)
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 6)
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

    private var inverted: Bool { highlighted || hovering }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Text(title)
                    .font(Typo.font(20, .medium))
                    .tracking(-0.5)
                    .foregroundStyle(inverted ? Theme.black : Theme.bone)
                    .lineLimit(1)
                Spacer(minLength: 16)
                Text(detail).textStyle(.meta, inverted ? Theme.black.opacity(0.65) : Theme.ash)
            }
            .padding(.horizontal, 24)
            .frame(height: 48)
            .background(inverted ? Theme.bone : .clear)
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
            HStack(spacing: 4) {
                GlyphButton(symbol: "chevron.left", label: "Back") { browser.view?.goBack() }
                    .disabled(!browser.canGoBack)
                GlyphButton(symbol: "chevron.right", label: "Forward") { browser.view?.goForward() }
                    .disabled(!browser.canGoForward)
                GlyphButton(symbol: "arrow.clockwise", label: "Reload") { browser.view?.reload() }
                Text(browser.title.isEmpty ? (url.host ?? "") : browser.title)
                    .textStyle(.meta, Theme.ash)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                if browser.loading { Spinner() }
                Button("Open in browser") { NSWorkspace.shared.open(browser.view?.url ?? url) }
                    .buttonStyle(.textual)
                    .padding(.horizontal, 10)
                Button("Done") { dismiss() }
                    .buttonStyle(.solid)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
            Rule(color: Theme.ruleStrong)
            WebViewBridge(url: url, state: browser)
        }
        .frame(width: 1080, height: 740)
        .background(Theme.black)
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

struct InstallSheet: View {
    let game: Game
    let onInstall: (URL, InstallSize?) -> Void
    let onCancel: () -> Void

    @State private var folder: URL
    @State private var size: InstallSize?
    @State private var measuring = true
    @State private var available: Int64?

    init(game: Game, onInstall: @escaping (URL, InstallSize?) -> Void, onCancel: @escaping () -> Void) {
        self.game = game
        self.onInstall = onInstall
        self.onCancel = onCancel
        _folder = State(initialValue: InstallLocation.folder(for: game.source))
    }

    private var writable: Bool { InstallLocation.isWritable(folder) }

    private var tooLarge: Bool {
        guard let size, let available else { return false }
        return size.total > available
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(game.name)
                .textStyle(.page)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            VStack(alignment: .leading, spacing: 0) {
                LineRow(title: "Location", value: InstallSheet.display(folder)) {
                    Button("Change…", action: chooseFolder).buttonStyle(.textual)
                }
                LineRow(title: "Size", value: measuring ? "Calculating" : size.map { Format.bytes($0.total) } ?? "Unknown")
                LineRow(title: "Available", value: available.map(Format.bytes) ?? "Unknown")
            }
            if !writable {
                Text("Mist can't write to this location.").textStyle(.meta, Theme.alert)
            } else if tooLarge {
                Text("Not enough space at this location.").textStyle(.meta, Theme.alert)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(.outline)
                    .keyboardShortcut(.cancelAction)
                Button("Install") { onInstall(folder, size) }
                    .buttonStyle(.solid)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!writable || tooLarge)
            }
        }
        .padding(32)
        .frame(width: 560)
        .background(Theme.ink)
        .task {
            available = InstallLocation.availableBytes(at: folder)
            size = await DownloadManager.measure(game)
            measuring = false
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.directoryURL = FileManager.default.fileExists(atPath: folder.path) ? folder : folder.deletingLastPathComponent()
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            folder = url
            available = InstallLocation.availableBytes(at: url)
        }
    }

    static func display(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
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
        VStack(alignment: .leading, spacing: 22) {
            Text(relocating ? "New location" : "Add app").textStyle(.page)
            if !relocating {
                Field(placeholder: "Name", text: $name, onSubmit: save)
            }
            Text(pick.path)
                .textStyle(.meta, Theme.ash)
                .lineLimit(2)
                .truncationMode(.middle)
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(.outline)
                    .keyboardShortcut(.cancelAction)
                Button(relocating ? "Update" : "Add", action: save)
                    .buttonStyle(.solid)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!relocating && trimmedName.isEmpty)
            }
        }
        .padding(32)
        .frame(width: 480)
        .background(Theme.ink)
    }

    private func save() {
        guard relocating || !trimmedName.isEmpty else { return }
        onSave(relocating ? pick.suggestedName : trimmedName)
    }
}
