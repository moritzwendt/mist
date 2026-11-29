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
        VStack(spacing: 0) {
            Color.clear.frame(height: Theme.titlebarInset)
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Mist")
                            .font(Theme.font(30, .semibold))
                            .foregroundStyle(Theme.text)
                        steps
                    }
                    if engineReady { accountsStep } else { engineStep }
                }
                .frame(width: 480, alignment: .leading)
                .padding(.top, 48)
                .padding(.bottom, 60)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
        .ignoresSafeArea()
    }

    private var steps: some View {
        HStack(spacing: 8) {
            step("Engine", active: true)
            step("Accounts", active: engineReady)
        }
    }

    private func step(_ title: String, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Rectangle()
                .fill(active ? Theme.text : Theme.lineStrong)
                .frame(height: 2)
            Text(title.uppercased())
                .font(Theme.font(10.5, .semibold))
                .tracking(0.9)
                .foregroundStyle(active ? Theme.text : Theme.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }

    private var engineStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Mist runs Windows games through Wine. The engine is downloaded once and takes about 200 MB.")
                .font(Theme.font(13))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Panel {
                SettingRow(title: "Wine engine", value: setup.wineInstalled ? "Installed" : "Not installed") {
                    if !setup.isWorking {
                        Button(setup.errorText == nil ? "Download" : "Try Again") { setup.runFullSetup() }
                            .buttonStyle(.action(.primary, compact: true))
                    }
                }
                if setup.isWorking {
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressLine(value: setup.downloadProgress, height: 2)
                        Text(setup.statusText)
                            .font(Theme.font(11.5))
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                    }
                    .padding(.bottom, 14)
                }
                if let error = setup.errorText, !setup.isWorking {
                    Text(error)
                        .font(Theme.font(11.5))
                        .foregroundStyle(Theme.negative)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 14)
                }
            }
        }
    }

    private var accountsStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            Panel {
                VStack(alignment: .leading, spacing: 0) {
                    SettingRow(title: "Steam", value: steamAuth.isLoggedIn ? steamAuth.accountName : nil) {
                        if steamAuth.isLoggedIn { StatusDot(color: Theme.positive) }
                    }
                    if !steamAuth.isLoggedIn {
                        SteamSignInPanel(auth: steamAuth)
                            .padding(.bottom, 16)
                    }
                }
                Hairline()
                VStack(alignment: .leading, spacing: 0) {
                    SettingRow(title: "Epic", value: processManager.epicLoggedIn ? processManager.epicUsername : nil) {
                        if processManager.epicLoggedIn {
                            StatusDot(color: Theme.positive)
                        } else {
                            Button(connectingEpic ? "Cancel" : "Connect") { connectingEpic.toggle() }
                                .buttonStyle(.action(connectingEpic ? .quiet : .secondary, compact: true))
                        }
                    }
                    if connectingEpic && !processManager.epicLoggedIn {
                        EpicSignInPanel(processManager: processManager)
                            .padding(.bottom, 16)
                    }
                }
            }
            HStack(spacing: 12) {
                Button(anyAccount ? "Continue" : "Skip for Now", action: onFinish)
                    .buttonStyle(.action(anyAccount ? .primary : .secondary))
                Spacer()
            }
        }
    }
}

struct SessionView: View {
    @ObservedObject var processManager: ProcessManager
    let rendererLabel: (Game) -> String
    let onClose: () -> Void
    @State private var showLog = false

    private var syncedAchievements: Int {
        processManager.outputLog.components(separatedBy: "\n").filter { $0.hasPrefix("  ✓ ") }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if !processManager.isRunning {
                    IconButton(symbol: "xmark", label: "Close", action: onClose)
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            Spacer(minLength: 20)
            if processManager.isRunning { running } else { ended }
            Spacer(minLength: 20)
            log
        }
    }

    private var running: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = processManager.launchedAt.map { context.date.timeIntervalSince($0) } ?? 0
            VStack(spacing: 12) {
                HStack(spacing: 7) {
                    StatusDot(color: Theme.positive)
                    Text(elapsed < 2.5 ? "LAUNCHING" : "RUNNING")
                        .font(Theme.font(10.5, .semibold))
                        .tracking(0.9)
                        .foregroundStyle(Theme.textTertiary)
                }
                Text(processManager.currentGame?.name ?? "Game")
                    .font(Theme.font(26, .semibold))
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)
                Text(Format.clock(elapsed))
                    .font(Theme.mono(34, .light))
                    .foregroundStyle(Theme.textSecondary)
                if let game = processManager.currentGame {
                    Text(rendererLabel(game))
                        .font(Theme.font(11.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Button { processManager.stop() } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .buttonStyle(.action(.secondary))
                .padding(.top, 14)
            }
        }
    }

    private var ended: some View {
        let duration = (processManager.endedAt ?? Date()).timeIntervalSince(processManager.launchedAt ?? Date())
        var summary = "Played \(Format.clock(duration))"
        if syncedAchievements > 0 {
            summary += " · \(syncedAchievements) achievement\(syncedAchievements == 1 ? "" : "s") synced"
        }
        return VStack(spacing: 12) {
            Text("SESSION ENDED")
                .font(Theme.font(10.5, .semibold))
                .tracking(0.9)
                .foregroundStyle(Theme.textTertiary)
            Text(processManager.currentGame?.name ?? "Game")
                .font(Theme.font(26, .semibold))
                .foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
            Text(summary)
                .font(Theme.font(12.5))
                .foregroundStyle(Theme.textSecondary)
            Button("Done", action: onClose)
                .buttonStyle(.action(.primary))
                .padding(.top, 14)
        }
    }

    private var log: some View {
        VStack(spacing: 0) {
            Hairline()
            Button {
                withAnimation(.easeOut(duration: 0.16)) { showLog.toggle() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .rotationEffect(.degrees(showLog ? 90 : 0))
                    Text("Log")
                        .font(Theme.font(12, .medium))
                    Spacer()
                }
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Theme.pagePadding)
                .frame(height: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            if showLog {
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(processManager.outputLog.isEmpty ? "Starting" : processManager.outputLog)
                            .font(Theme.mono(11))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(.horizontal, Theme.pagePadding)
                            .padding(.vertical, 12)
                            .id("end")
                    }
                    .frame(height: 230)
                    .background(Theme.surface)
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

    @Environment(\.dismiss) private var dismiss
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
        return Array(games.filter { $0.name.localizedCaseInsensitiveContains(needle) }.prefix(8))
    }

    private var storeHits: [StoreSearchResult] { Array(storeResults.prefix(8)) }

    private var hits: [Hit] {
        libraryHits.map { Hit.game($0) } + storeHits.map { Hit.store($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                TextField("", text: $query, prompt: Text("Search library and Steam").foregroundColor(Theme.textTertiary))
                    .textFieldStyle(.plain)
                    .font(Theme.font(15))
                    .foregroundStyle(Theme.text)
                    .focused($focused)
                if searching { Spinner() }
            }
            .padding(.horizontal, 16)
            .frame(height: 54)
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if needle.isEmpty {
                        EmptyView()
                    } else if hits.isEmpty && !searching {
                        Text("No results")
                            .font(Theme.font(12.5))
                            .foregroundStyle(Theme.textTertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    } else {
                        if !libraryHits.isEmpty {
                            group("Library") {
                                ForEach(Array(libraryHits.enumerated()), id: \.element.id) { index, game in
                                    PaletteRow(title: game.name,
                                               detail: game.isInstalled ? "Installed" : game.sourceLabel,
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
                }
                .padding(10)
            }
        }
        .frame(width: 580, height: 420)
        .background(Theme.surface)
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
            dismiss()
            return .handled
        }
    }

    private func group<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(title: title)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
            rows()
        }
    }

    private func activate(_ hit: Hit) {
        switch hit {
        case .game(let game): onSelectGame(game)
        case .store(let item): onSelectStore(item.appid)
        }
        dismiss()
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
            HStack(spacing: 10) {
                Text(title)
                    .font(Theme.font(13))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Text(detail)
                    .font(Theme.font(11.5))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(highlighted ? Theme.hover : hovering ? Theme.raised : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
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
            HStack(spacing: 2) {
                IconButton(symbol: "chevron.left", label: "Back") { browser.view?.goBack() }
                    .disabled(!browser.canGoBack)
                IconButton(symbol: "chevron.right", label: "Forward") { browser.view?.goForward() }
                    .disabled(!browser.canGoForward)
                IconButton(symbol: "arrow.clockwise", label: "Reload") { browser.view?.reload() }
                Text(browser.title.isEmpty ? (url.host ?? "") : browser.title)
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                if browser.loading { Spinner() }
                IconButton(symbol: "safari", label: "Open in Browser") {
                    NSWorkspace.shared.open(browser.view?.url ?? url)
                }
                Button("Done") { dismiss() }
                    .buttonStyle(.action(.secondary, compact: true))
                    .keyboardShortcut(.cancelAction)
                    .padding(.leading, 6)
            }
            .padding(.horizontal, 10)
            .frame(height: 46)
            .background(Theme.surface)
            Hairline()
            WebViewBridge(url: url, state: browser)
        }
        .frame(width: 1000, height: 700)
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
        VStack(alignment: .leading, spacing: 18) {
            Text(relocating ? "Update Location" : "Add App")
                .font(Theme.font(15, .semibold))
                .foregroundStyle(Theme.text)
            VStack(alignment: .leading, spacing: 8) {
                if !relocating {
                    InputField(placeholder: "Name", text: $name, onSubmit: save)
                }
                Text(pick.path)
                    .font(Theme.mono(10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(.action(.secondary))
                    .keyboardShortcut(.cancelAction)
                Button(relocating ? "Update" : "Add", action: save)
                    .buttonStyle(.action(.primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!relocating && trimmedName.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 400)
        .background(Theme.surface)
    }

    private func save() {
        guard relocating || !trimmedName.isEmpty else { return }
        onSave(relocating ? pick.suggestedName : trimmedName)
    }
}

struct InstallToast: View {
    let game: Game
    let onPlay: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            StatusDot(color: Theme.positive)
            VStack(alignment: .leading, spacing: 2) {
                Text(game.name)
                    .font(Theme.font(12.5, .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text("Installed")
                    .font(Theme.font(11.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 8)
            Button(action: onPlay) {
                Label("Play", systemImage: "play.fill")
            }
            .buttonStyle(.action(.primary, compact: true))
            IconButton(symbol: "xmark", label: "Dismiss", size: 24, action: onDismiss)
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .frame(width: 330)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.lineStrong, lineWidth: 1))
        .shadow(color: .black.opacity(0.55), radius: 18, y: 6)
    }
}
