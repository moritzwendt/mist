import SwiftUI
import AVKit
import AVFoundation

struct Flow: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width && !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

struct TagChip: View {
    let title: String

    var body: some View {
        Text(title)
            .textStyle(.label, Theme.ash)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Theme.ruleStrong, lineWidth: 1))
    }
}

struct MediaStrip: View {
    let items: [MediaItem]
    let onSelect: (Int) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    MediaThumb(item: item) { onSelect(index) }
                }
            }
        }
        .frame(height: 214)
    }
}

private struct MediaThumb: View {
    let item: MediaItem
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Framed {
                ZStack {
                    RemoteImage(urls: [item.thumbnail]) { Theme.ink }
                    Color.black.opacity(hovering ? 0 : 0.08)
                    if item.isTrailer {
                        Image(systemName: "play.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.bone)
                            .frame(width: 52, height: 52)
                            .glassSurface(in: Circle())
                            .scaleEffect(hovering ? 1.06 : 1)
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: Radius.media, style: .continuous)
                .strokeBorder(Theme.bone.opacity(hovering ? 0.5 : 0), lineWidth: 1))
            .frame(width: 380, height: 214)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .accessibilityLabel(item.isTrailer ? "Play trailer" : "Open screenshot")
    }
}

struct MediaViewer: View {
    let items: [MediaItem]
    @Binding var index: Int?
    @FocusState private var focused: Bool

    var body: some View {
        if let current = index, items.indices.contains(current) {
            ZStack {
                Color.black.opacity(0.95)
                    .contentShape(Rectangle())
                    .onTapGesture { close() }
                VStack(spacing: 18) {
                    stage(items[current])
                        .id(items[current].id)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .frame(maxWidth: 1500)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
                    HStack {
                        Text(caption(items[current])).textStyle(.meta, Theme.ash).lineLimit(1)
                        Spacer()
                        Text("\(current + 1) of \(items.count)").textStyle(.meta, Theme.ash)
                    }
                    .frame(maxWidth: 1500)
                }
                .padding(.horizontal, 104)
                .padding(.top, 56)
                .padding(.bottom, 40)
                HStack {
                    ViewerButton(symbol: "chevron.left", label: "Previous") { step(-1) }
                        .disabled(current == 0)
                    Spacer()
                    ViewerButton(symbol: "chevron.right", label: "Next") { step(1) }
                        .disabled(current >= items.count - 1)
                }
                .padding(.horizontal, 32)
                VStack {
                    HStack {
                        Spacer()
                        ViewerButton(symbol: "xmark", label: "Close") { close() }
                    }
                    Spacer()
                }
                .padding(.top, 20)
                .padding(.trailing, 24)
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(.leftArrow) { step(-1); return .handled }
            .onKeyPress(.rightArrow) { step(1); return .handled }
            .onKeyPress(.escape) { close(); return .handled }
            .onExitCommand { close() }
            .onAppear { focused = true }
            .transition(.opacity)
        }
    }

    @ViewBuilder private func stage(_ item: MediaItem) -> some View {
        switch item {
        case .trailer(_, _, let thumbnail, let stream):
            TrailerPlayer(url: stream, poster: thumbnail)
        case .screenshot(_, let thumbnail, let full):
            ZStack {
                Theme.ink
                FitImage(url: thumbnail)
                FitImage(url: full)
            }
        }
    }

    private func caption(_ item: MediaItem) -> String {
        switch item {
        case .trailer(_, let name, _, _): return name
        case .screenshot: return "Screenshot"
        }
    }

    private func step(_ delta: Int) {
        guard let current = index else { return }
        let next = current + delta
        guard items.indices.contains(next) else { return }
        index = next
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.15)) { index = nil }
    }
}

private struct ViewerButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.bone)
                .frame(width: 44, height: 44)
                .glassSurface(in: Circle(), interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? (hovering ? 1 : 0.85) : 0.25)
        .onHover { hovering = $0 && isEnabled }
        .help(label)
        .accessibilityLabel(label)
    }
}

struct FitImage: View {
    let url: URL

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else {
                Color.clear
            }
        }
    }
}

struct TrailerPlayer: View {
    let url: URL
    let poster: URL

    var body: some View {
        ZStack {
            Theme.ink
            FitImage(url: poster)
            PlayerSurface(url: url)
        }
    }
}

private struct PlayerSurface: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.videoGravity = .resizeAspect
        let player = AVPlayer(url: url)
        view.player = player
        player.play()
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {}

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player?.pause()
        nsView.player = nil
    }
}

struct LoopingVideo: NSViewRepresentable {
    let url: URL

    final class PlayerView: NSView {
        let playerLayer = AVPlayerLayer()
        var looper: AVPlayerLooper?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            playerLayer.videoGravity = .resizeAspect
            layer?.addSublayer(playerLayer)
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            playerLayer.frame = bounds
        }
    }

    func makeNSView(context: Context) -> PlayerView {
        let view = PlayerView()
        let player = AVQueuePlayer()
        player.isMuted = true
        view.looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        view.playerLayer.player = player
        player.play()
        return view
    }

    func updateNSView(_ nsView: PlayerView, context: Context) {}

    static func dismantleNSView(_ nsView: PlayerView, coordinator: ()) {
        nsView.playerLayer.player?.pause()
        nsView.playerLayer.player = nil
        nsView.looper = nil
    }
}

struct RichContent: View {
    let blocks: [RichBlock]
    var maxWidth: CGFloat = 760

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: maxWidth, alignment: .leading)
    }

    @ViewBuilder private func view(for block: RichBlock) -> some View {
        switch block {
        case .heading(let text):
            Text(text)
                .textStyle(.heading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
        case .paragraph(let text):
            Text(text)
                .font(Typo.font(15))
                .tracking(-0.1)
                .lineSpacing(5)
                .foregroundStyle(Theme.bone.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Rectangle().fill(Theme.ash).frame(width: 4, height: 4).offset(y: -4)
                Text(text)
                    .font(Typo.font(15))
                    .tracking(-0.1)
                    .lineSpacing(5)
                    .foregroundStyle(Theme.bone.opacity(0.86))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        case .image(let url, let aspect, let width):
            RichImage(url: url, aspect: aspect, width: width, maxWidth: maxWidth)
        case .video(let poster, let source, let aspect, let width):
            RichVideo(poster: poster, source: source, aspect: aspect, width: width, maxWidth: maxWidth)
        }
    }
}

private struct RichImage: View {
    let url: URL
    let aspect: CGFloat?
    let width: CGFloat?
    let maxWidth: CGFloat

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else if phase.error != nil {
                Color.clear.frame(height: 0)
            } else {
                Theme.ink
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .frame(maxWidth: min(width ?? maxWidth, maxWidth), alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
    }
}

private struct RichVideo: View {
    let poster: URL
    let source: URL?
    let aspect: CGFloat?
    let width: CGFloat?
    let maxWidth: CGFloat
    @State private var hovering = false

    var body: some View {
        ZStack {
            AsyncImage(url: poster) { phase in
                if let image = phase.image { image.resizable().scaledToFit() } else { Theme.ink }
            }
            if hovering, let source {
                LoopingVideo(url: source)
            }
        }
        .aspectRatio(aspect ?? 16 / 9, contentMode: .fit)
        .frame(maxWidth: min(width ?? maxWidth, maxWidth), alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: Radius.media, style: .continuous))
        .onHover { hovering = $0 }
    }
}

enum RichLayout {
    static func collapsed(_ blocks: [RichBlock], budget: CGFloat, width: CGFloat) -> [RichBlock] {
        var used: CGFloat = 0
        var result: [RichBlock] = []
        for block in blocks {
            let cost = estimate(block, width: width)
            if used + cost > budget && !result.isEmpty { break }
            result.append(block)
            used += cost
        }
        return result
    }

    private static func estimate(_ block: RichBlock, width: CGFloat) -> CGFloat {
        let charsPerLine = max(40, width / 7.6)
        switch block {
        case .heading: return 48
        case .paragraph(let text), .bullet(let text):
            let length = CGFloat(text.characters.count)
            return ceil(length / charsPerLine) * 25 + 14
        case .image(_, let aspect, let natural), .video(_, _, let aspect, let natural):
            let shown = min(natural ?? width, width)
            return shown / (aspect ?? 16 / 9) + 14
        }
    }
}
