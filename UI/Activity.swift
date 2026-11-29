import SwiftUI

struct ActivityCapsule: View {
    @ObservedObject var downloads: SteamDownloadManager
    @ObservedObject var processManager: ProcessManager
    let finishedGame: Game?
    let sessionVisible: Bool
    let onOpenSession: () -> Void
    let onPlayFinished: () -> Void
    let onDismissFinished: () -> Void

    @State private var showQueue = false

    private enum Mode {
        case running(Game)
        case finished(Game)
        case epic(String)
        case download(DownloadQueueItem)

        var key: String {
            switch self {
            case .running(let game): return "running-\(game.id)"
            case .finished(let game): return "finished-\(game.id)"
            case .epic: return "epic"
            case .download(let item): return "download-\(item.id)"
            }
        }
    }

    private var mode: Mode? {
        if processManager.isRunning, let game = processManager.currentGame, !sessionVisible { return .running(game) }
        if let finishedGame { return .finished(finishedGame) }
        if processManager.epicInstalling { return .epic(processManager.epicInstallProgress) }
        if let item = downloads.queue.first(where: { $0.state == .downloading }) ?? downloads.queue.first {
            return .download(item)
        }
        return nil
    }

    private var queueCount: Int { downloads.queue.count + (processManager.epicInstalling ? 1 : 0) }

    var body: some View {
        ZStack {
            if let mode {
                capsule(for: mode)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: mode?.key)
        .padding(.bottom, Space.xl)
    }

    private func capsule(for mode: Mode) -> some View {
        HStack(spacing: Space.m) {
            switch mode {
            case .running(let game): running(game)
            case .finished(let game): finished(game)
            case .epic(let status): epic(status)
            case .download(let item): download(item)
            }
        }
        .padding(.leading, Space.m)
        .padding(.trailing, Space.s)
        .padding(.vertical, 10)
        .frame(width: 440)
        .glassSurface(in: RoundedRectangle(cornerRadius: Radius.floating, style: .continuous),
                      interactive: true, tint: Color.black.opacity(0.25))
        .popover(isPresented: $showQueue, arrowEdge: .top) {
            DownloadsPanel(downloads: downloads, processManager: processManager)
        }
    }

    private func running(_ game: Game) -> some View {
        Group {
            thumb(CoverArt(game: game, monogramSize: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text(game.name).textStyle(.headline).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let elapsed = processManager.launchedAt.map { context.date.timeIntervalSince($0) } ?? 0
                    HStack(spacing: 6) {
                        StatusDot(color: Theme.positive, size: 5)
                        Text("Running  \(Format.clock(elapsed))").textStyle(.data, Theme.textSecondary)
                    }
                }
            }
            Spacer(minLength: Space.s)
            GlyphButton(symbol: "arrow.up.left.and.arrow.down.right", label: "Show session", action: onOpenSession)
            GlyphButton(symbol: "stop.fill", label: "Stop", tint: Theme.negative) { processManager.stop() }
        }
    }

    private func finished(_ game: Game) -> some View {
        Group {
            thumb(CoverArt(game: game, monogramSize: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text(game.name).textStyle(.headline).lineLimit(1)
                HStack(spacing: 6) {
                    StatusDot(color: Theme.positive, size: 5)
                    Text("Ready to play").textStyle(.data, Theme.textSecondary)
                }
            }
            Spacer(minLength: Space.s)
            Button(action: onPlayFinished) {
                Label("Play", systemImage: "play.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.black)
            }
            .glassButton(prominent: true)
            .tint(Theme.signal)
            .buttonBorderShape(.roundedRectangle(radius: Radius.control))
            GlyphButton(symbol: "xmark", label: "Dismiss", action: onDismissFinished)
        }
        .task(id: game.id) {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            onDismissFinished()
        }
    }

    private func epic(_ status: String) -> some View {
        Group {
            thumb(Theme.raised.overlay(Image(systemName: "e.circle").foregroundStyle(Theme.textTertiary)))
            VStack(alignment: .leading, spacing: 6) {
                Text("Installing from Epic").textStyle(.headline).lineLimit(1)
                Text(status.isEmpty ? "Starting" : status).textStyle(.data, Theme.textSecondary).lineLimit(1)
                ProgressBar(value: nil, height: 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            queueButton
        }
    }

    private func download(_ item: DownloadQueueItem) -> some View {
        Group {
            thumb(RemoteImage(urls: item.coverURL.map { [$0] } ?? []) { Theme.raised })
            VStack(alignment: .leading, spacing: 6) {
                Text(item.name).textStyle(.headline).lineLimit(1)
                Text(DownloadText.status(item))
                    .textStyle(.data, item.isFailed ? Theme.negative : Theme.textSecondary)
                    .lineLimit(1)
                ProgressBar(value: item.state == .downloading ? item.progress : (item.progress ?? 0), height: 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            switch item.state {
            case .downloading:
                GlyphButton(symbol: "pause.fill", label: "Pause") { downloads.pause(id: item.id) }
            case .paused:
                GlyphButton(symbol: "play.fill", label: "Resume") { downloads.resume(id: item.id) }
            case .failed:
                GlyphButton(symbol: "arrow.clockwise", label: "Retry") { downloads.retry(id: item.id) }
            case .queued, .done:
                EmptyView()
            }
            queueButton
        }
    }

    private var queueButton: some View {
        Button { showQueue.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 11, weight: .semibold))
                if queueCount > 1 {
                    Text("\(queueCount)").textStyle(.data, Theme.textSecondary)
                }
            }
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, Space.s)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show downloads")
        .accessibilityLabel("Show downloads")
    }

    private func thumb<Content: View>(_ content: Content) -> some View {
        MediaFrame(radius: Radius.tag) { content }
            .frame(width: 28, height: 42)
    }
}

struct DownloadsPanel: View {
    @ObservedObject var downloads: SteamDownloadManager
    @ObservedObject var processManager: ProcessManager

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Eyebrow(text: "Downloads", color: Theme.textSecondary)
                Spacer()
                Text("\(downloads.queue.count + (processManager.epicInstalling ? 1 : 0))")
                    .textStyle(.data, Theme.textTertiary)
            }
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.m)
            Hairline()
            if downloads.queue.isEmpty && !processManager.epicInstalling {
                Text("Nothing in the queue")
                    .textStyle(.callout, Theme.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Space.xl)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if processManager.epicInstalling {
                            HStack(spacing: Space.m) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Epic install").textStyle(.headline)
                                    Text(processManager.epicInstallProgress).textStyle(.data, Theme.textSecondary).lineLimit(1)
                                    ProgressBar(value: nil, height: 2)
                                }
                            }
                            .padding(.horizontal, Space.l)
                            .padding(.vertical, Space.m)
                            Hairline()
                        }
                        ForEach(Array(downloads.queue.enumerated()), id: \.element.id) { index, item in
                            QueueRow(item: item, isFirst: index == 0, isLast: index == downloads.queue.count - 1, downloads: downloads)
                            if index < downloads.queue.count - 1 { Hairline() }
                        }
                    }
                }
                .frame(maxHeight: 380)
            }
        }
        .frame(width: 420)
    }
}

private struct QueueRow: View {
    let item: DownloadQueueItem
    let isFirst: Bool
    let isLast: Bool
    @ObservedObject var downloads: SteamDownloadManager

    var body: some View {
        HStack(spacing: Space.m) {
            MediaFrame(radius: Radius.tag) {
                RemoteImage(urls: item.coverURL.map { [$0] } ?? []) { Theme.raised }
            }
            .frame(width: 28, height: 42)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(item.name).textStyle(.headline).lineLimit(1)
                    if item.pubfileID != nil { Tag(text: "Workshop") }
                }
                Text(DownloadText.status(item))
                    .textStyle(.data, item.isFailed ? Theme.negative : Theme.textSecondary)
                    .lineLimit(2)
                if item.state == .downloading || item.state == .paused {
                    ProgressBar(value: item.state == .downloading ? item.progress : (item.progress ?? 0), height: 2)
                }
            }
            Spacer(minLength: Space.s)
            HStack(spacing: 0) {
                switch item.state {
                case .downloading:
                    GlyphButton(symbol: "pause.fill", label: "Pause") { downloads.pause(id: item.id) }
                case .paused:
                    GlyphButton(symbol: "play.fill", label: "Resume") { downloads.resume(id: item.id) }
                case .failed:
                    GlyphButton(symbol: "arrow.clockwise", label: "Retry") { downloads.retry(id: item.id) }
                case .queued, .done:
                    EmptyView()
                }
                GlyphButton(symbol: "chevron.up", label: "Move up") { downloads.moveUp(id: item.id) }
                    .disabled(isFirst)
                GlyphButton(symbol: "chevron.down", label: "Move down") { downloads.moveDown(id: item.id) }
                    .disabled(isLast)
                GlyphButton(symbol: "xmark", label: "Cancel") { downloads.cancel(id: item.id) }
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
    }
}
