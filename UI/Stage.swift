import SwiftUI

struct Stage<Actions: View>: View {
    let art: [URL]
    var fallbackGame: Game? = nil
    var eyebrow: String? = nil
    let title: String
    var meta: [String] = []
    var height: CGFloat = 600
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .frame(height: height)
                .frame(maxWidth: .infinity)
                .overlay { artwork }
                .clipped()
                .extendsUnderChrome()
            LinearGradient(stops: [
                .init(color: .black.opacity(0.88), location: 0),
                .init(color: .black.opacity(0.5), location: 0.38),
                .init(color: .black.opacity(0), location: 0.72),
            ], startPoint: .leading, endPoint: .trailing)
            LinearGradient(stops: [
                .init(color: .black.opacity(0.55), location: 0),
                .init(color: .black.opacity(0), location: 0.2),
                .init(color: .black.opacity(0), location: 0.5),
                .init(color: .black, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            copy
                .padding(.horizontal, Space.page)
                .padding(.bottom, 52)
        }
        .frame(height: height)
    }

    @ViewBuilder private var artwork: some View {
        if art.isEmpty {
            blurred
        } else {
            RemoteImage(urls: art) { blurred }
        }
    }

    @ViewBuilder private var blurred: some View {
        if let fallbackGame {
            CoverArt(game: fallbackGame, monogramSize: 120)
                .blur(radius: 70)
                .opacity(0.5)
        } else {
            Theme.ink
        }
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let eyebrow {
                Text(eyebrow)
                    .textStyle(.meta, Theme.bone.opacity(0.72))
                    .padding(.bottom, 12)
            }
            Text(title)
                .textStyle(.stage)
                .lineLimit(2)
                .minimumScaleFactor(0.42)
                .shadow(color: .black.opacity(0.35), radius: 30, y: 8)
            if !meta.isEmpty {
                HStack(spacing: 22) {
                    ForEach(Array(meta.enumerated()), id: \.offset) { _, item in
                        Text(item).textStyle(.meta, Theme.bone.opacity(0.78))
                    }
                }
                .padding(.top, 16)
            }
            actions()
                .padding(.top, 30)
        }
        .frame(maxWidth: 940, alignment: .leading)
    }
}

extension Stage where Actions == EmptyView {
    init(art: [URL], fallbackGame: Game? = nil, eyebrow: String? = nil, title: String, meta: [String] = [], height: CGFloat = 600) {
        self.init(art: art, fallbackGame: fallbackGame, eyebrow: eyebrow, title: title, meta: meta, height: height) { EmptyView() }
    }
}

struct GameStageActions: View {
    let game: Game
    let download: DownloadQueueItem?
    let commands: GameCommands
    var showDetails: (() -> Void)? = nil

    private var activeDownload: DownloadQueueItem? {
        guard let download, download.state != .done else { return nil }
        return download
    }

    var body: some View {
        if let item = activeDownload {
            DownloadStrip(item: item, commands: commands)
                .frame(width: 440)
        } else {
            HStack(spacing: 10) {
                primary
                if let showDetails {
                    Button("Details", action: showDetails).buttonStyle(.outlineLarge)
                }
                if game.isInstalled || game.source == .custom {
                    MoreButton(large: true) {
                        GameMenuItems(game: game, commands: commands, includeOpen: false, includePrimary: false)
                    }
                }
            }
        }
    }

    @ViewBuilder private var primary: some View {
        if game.isInstalled {
            Button { commands.play(game) } label: {
                Label(commands.playTitle(for: game), systemImage: "play.fill")
            }
            .buttonStyle(.solidLarge)
        } else if game.source == .custom {
            Button("Locate…") { commands.locate(game) }.buttonStyle(.solidLarge)
        } else {
            Button { commands.install(game) } label: {
                Label("Install", systemImage: "arrow.down")
            }
            .buttonStyle(.solidLarge)
        }
    }
}

struct DownloadStrip: View {
    let item: DownloadQueueItem
    let commands: GameCommands

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(DownloadText.status(item))
                    .textStyle(.meta, item.isFailed ? Theme.alert : Theme.bone)
                    .lineLimit(1)
                Spacer(minLength: 8)
                switch item.state {
                case .downloading:
                    GlyphButton(symbol: "pause.fill", label: "Pause") { commands.pause(item.id) }
                case .paused:
                    GlyphButton(symbol: "play.fill", label: "Resume") { commands.resume(item.id) }
                case .failed:
                    GlyphButton(symbol: "arrow.clockwise", label: "Retry") { commands.retry(item.id) }
                case .queued, .done:
                    EmptyView()
                }
                GlyphButton(symbol: "xmark", label: "Cancel") { commands.cancel(item.id) }
            }
            ProgressLine(value: item.state == .downloading ? item.progress : (item.progress ?? 0), height: 3)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassSurface(in: RoundedRectangle(cornerRadius: Radius.floating, style: .continuous))
    }
}

enum DownloadText {
    static func status(_ item: DownloadQueueItem) -> String {
        switch item.state {
        case .queued: return item.size.map { "Queued   \(Format.bytes($0.total))" } ?? "Queued"
        case .paused: return item.progress.map { "Paused at \(Format.percent($0))" } ?? "Paused"
        case .failed(let message): return message
        case .done: return "Done"
        case .downloading:
            guard let progress = item.progress, item.statusText == "Downloading" else {
                return item.statusText.isEmpty ? "Starting" : item.statusText
            }
            var parts: [String] = [Format.percent(progress)]
            if let done = item.downloadedBytes, let total = item.size?.total {
                parts.append("\(Format.bytes(done)) of \(Format.bytes(total))")
            }
            if let speed = item.speedFormatted { parts.append(speed) }
            if let eta = item.etaFormatted { parts.append(eta) }
            return parts.joined(separator: "   ")
        }
    }
}

extension DownloadText {
    static func lines(_ item: DownloadQueueItem) -> String {
        let parts = status(item).components(separatedBy: "   ")
        guard item.state == .downloading, parts.count > 2 else { return parts.joined(separator: "   ") }
        return parts.prefix(2).joined(separator: "   ") + "\n" + parts.dropFirst(2).joined(separator: "   ")
    }
}

extension DownloadQueueItem {
    var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }
}
