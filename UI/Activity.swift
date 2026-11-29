import SwiftUI

struct ActivityCapsule: View {
    @ObservedObject var processManager: ProcessManager
    let finishedGame: Game?
    let sessionVisible: Bool
    let onOpenSession: () -> Void
    let onPlayFinished: () -> Void
    let onDismissFinished: () -> Void

    private enum Mode {
        case running(Game)
        case finished(Game)

        var key: String {
            switch self {
            case .running(let game): return "running-\(game.id)"
            case .finished(let game): return "finished-\(game.id)"
            }
        }
    }

    private var mode: Mode? {
        if processManager.isActive, let game = processManager.currentGame, !sessionVisible { return .running(game) }
        if let finishedGame { return .finished(finishedGame) }
        return nil
    }

    var body: some View {
        ZStack {
            if let mode {
                capsule(mode)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: mode?.key)
        .padding(.bottom, 24)
    }

    private func capsule(_ mode: Mode) -> some View {
        HStack(spacing: 14) {
            switch mode {
            case .running(let game): running(game)
            case .finished(let game): finished(game)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .frame(width: 460)
        .glassSurface(in: RoundedRectangle(cornerRadius: Radius.floating, style: .continuous), interactive: true)
    }

    private func thumb(_ game: Game) -> some View {
        Framed(radius: Radius.control) { CoverArt(game: game, monogramSize: 10) }
            .frame(width: 30, height: 45)
    }

    private func running(_ game: Game) -> some View {
        Group {
            thumb(game)
            VStack(alignment: .leading, spacing: 4) {
                Text(game.name).font(Typo.font(15, .medium)).tracking(-0.3).foregroundStyle(Theme.bone).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let elapsed = processManager.launchedAt.map { context.date.timeIntervalSince($0) } ?? 0
                    HStack(spacing: 8) {
                        Dot()
                        Text(processManager.isRunning ? "Running  \(Format.clock(elapsed))" : "Starting")
                            .textStyle(.meta, Theme.ash)
                    }
                }
            }
            Spacer(minLength: 8)
            Button("Open", action: onOpenSession).buttonStyle(.outline)
            Button("Stop") { processManager.stop() }.buttonStyle(.danger)
        }
    }

    private func finished(_ game: Game) -> some View {
        Group {
            thumb(game)
            VStack(alignment: .leading, spacing: 4) {
                Text(game.name).font(Typo.font(15, .medium)).tracking(-0.3).foregroundStyle(Theme.bone).lineLimit(1)
                Text("Installed and ready").textStyle(.meta, Theme.ash)
            }
            Spacer(minLength: 8)
            Button(action: onPlayFinished) {
                Label("Play", systemImage: "play.fill")
            }
            .buttonStyle(.solid)
            GlyphButton(symbol: "xmark", label: "Dismiss", action: onDismissFinished)
        }
        .task(id: game.id) {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            onDismissFinished()
        }
    }
}

struct DownloadsPanel: View {
    @ObservedObject var downloads: SteamDownloadManager
    @ObservedObject var processManager: ProcessManager

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Downloads").textStyle(.heading)
                Spacer()
                Text("\(downloads.queue.count + (processManager.epicInstalling ? 1 : 0))").textStyle(.meta, Theme.ash)
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 12)
            Rule(color: Theme.ruleStrong)
            if downloads.queue.isEmpty && !processManager.epicInstalling {
                Text("Nothing in the queue")
                    .textStyle(.body, Theme.ash)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if processManager.epicInstalling {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Epic install").font(Typo.font(15, .medium)).foregroundStyle(Theme.bone)
                                Text(processManager.epicInstallProgress).textStyle(.meta, Theme.ash).lineLimit(1)
                                ProgressLine(value: nil, height: 2)
                            }
                            .padding(18)
                            Rule()
                        }
                        ForEach(Array(downloads.queue.enumerated()), id: \.element.id) { index, item in
                            QueueRow(item: item, isFirst: index == 0, isLast: index == downloads.queue.count - 1, downloads: downloads)
                        }
                    }
                }
                .frame(maxHeight: 400)
            }
        }
        .frame(width: 440)
        .background(Theme.ink)
    }
}

private struct QueueRow: View {
    let item: DownloadQueueItem
    let isFirst: Bool
    let isLast: Bool
    @ObservedObject var downloads: SteamDownloadManager

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Framed(radius: Radius.control) {
                    RemoteImage(urls: item.coverURL.map { [$0] } ?? []) { Theme.ruleStrong }
                }
                .frame(width: 30, height: 45)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.name).font(Typo.font(15, .medium)).tracking(-0.3).foregroundStyle(Theme.bone).lineLimit(1)
                        if item.pubfileID != nil { Text("Workshop").textStyle(.label, Theme.ash) }
                    }
                    Text(DownloadText.status(item))
                        .textStyle(.meta, item.isFailed ? Theme.alert : Theme.ash)
                        .lineLimit(2)
                    if item.state == .downloading || item.state == .paused {
                        ProgressLine(value: item.state == .downloading ? item.progress : (item.progress ?? 0), height: 2)
                    }
                }
                Spacer(minLength: 8)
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
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            Rule()
        }
    }
}
