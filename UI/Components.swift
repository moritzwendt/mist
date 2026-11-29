import SwiftUI
import AppKit

struct Hairline: View {
    var vertical = false
    var color: Color = Theme.line

    var body: some View {
        Rectangle()
            .fill(color)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

struct Eyebrow: View {
    let text: String
    var color: Color = Theme.textTertiary

    var body: some View {
        Text(text).textStyle(.eyebrow, color)
    }
}

struct SectionRule: View {
    let title: String
    var count: Int? = nil

    var body: some View {
        HStack(alignment: .center, spacing: Space.m) {
            Eyebrow(text: title, color: Theme.textSecondary)
            Hairline()
            if let count {
                Text(String(format: "%02d", count)).textStyle(.data, Theme.textTertiary)
            }
        }
    }
}

struct PageTitle: View {
    let eyebrow: String
    let title: String
    var count: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Eyebrow(text: eyebrow)
            HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                Text(title).textStyle(.title)
                if let count {
                    Text("\(count)").textStyle(.data, Theme.textTertiary)
                }
            }
        }
    }
}

struct StatusDot: View {
    let color: Color
    var size: CGFloat = 6

    var body: some View {
        Circle().fill(color).frame(width: size, height: size)
    }
}

struct Tag: View {
    let text: String
    var color: Color = Theme.textSecondary

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .tracking(0.4)
            .textCase(.uppercase)
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .frame(height: 17)
            .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: Radius.tag, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.tag, style: .continuous).strokeBorder(Theme.lineStrong, lineWidth: 1))
    }
}

struct ProgressBar: View {
    var value: Double?
    var height: CGFloat = 2
    var tint: Color = Theme.signal

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                if let value {
                    Capsule()
                        .fill(tint)
                        .frame(width: max(height, geo.size.width * CGFloat(max(0, min(1, value)))))
                        .animation(.easeOut(duration: 0.3), value: value)
                } else {
                    TimelineView(.animation) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        let phase = CGFloat(t.truncatingRemainder(dividingBy: 1.5) / 1.5)
                        let segment = geo.size.width * 0.3
                        Capsule()
                            .fill(tint)
                            .frame(width: segment)
                            .offset(x: -segment + (geo.size.width + segment) * phase)
                    }
                }
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
    }
}

struct Spinner: View {
    var body: some View {
        ProgressView().controlSize(.small)
    }
}

struct RemoteImage<Fallback: View>: View {
    let urls: [URL]
    @ViewBuilder var fallback: () -> Fallback
    @State private var attempt = 0

    var body: some View {
        if attempt < urls.count {
            AsyncImage(url: urls[attempt]) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    fallback().onAppear { attempt += 1 }
                default:
                    Theme.raised
                }
            }
            .id(attempt)
        } else {
            fallback()
        }
    }
}

struct CoverArt: View {
    let game: Game
    var monogramSize: CGFloat = 22

    var body: some View {
        RemoteImage(urls: game.coverCandidates) {
            ZStack {
                Theme.raised
                Text(game.monogram)
                    .font(.system(size: monogramSize, weight: .light, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }
}

struct MediaFrame<Content: View>: View {
    var radius: CGFloat = Radius.media
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
    }
}

struct Thumbnail: View {
    let url: URL?
    var radius: CGFloat = Radius.media

    var body: some View {
        MediaFrame(radius: radius) {
            RemoteImage(urls: url.map { [$0] } ?? []) { Theme.raised }
        }
    }
}

struct AccountAvatar: View {
    let url: URL?
    let name: String
    var size: CGFloat = 22

    var body: some View {
        RemoteImage(urls: url.map { [$0] } ?? []) {
            ZStack {
                Theme.raised
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Theme.line, lineWidth: 1))
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, Space.l)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
    }
}

struct FactRow<Trailing: View>: View {
    let label: String
    let value: String
    var mono = true
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text(label)
                .textStyle(.callout, Theme.textTertiary)
                .fixedSize()
            Spacer(minLength: Space.m)
            Text(value)
                .textStyle(mono ? .data : .callout, Theme.text)
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .layoutPriority(1)
            trailing()
        }
        .padding(.vertical, 11)
    }
}

extension FactRow where Trailing == EmptyView {
    init(label: String, value: String, mono: Bool = true) {
        self.init(label: label, value: value, mono: mono) { EmptyView() }
    }
}

struct EmptyState<Actions: View>: View {
    let title: String
    var message: String? = nil
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: Space.m) {
            Text(title).textStyle(.heading)
            if let message {
                Text(message)
                    .textStyle(.body, Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
            }
            actions().padding(.top, Space.s)
        }
        .frame(maxWidth: .infinity)
    }
}

extension EmptyState where Actions == EmptyView {
    init(title: String, message: String? = nil) {
        self.init(title: title, message: message) { EmptyView() }
    }
}

struct SignalLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.black)
    }
}

struct GlyphButton: View {
    let symbol: String
    let label: String
    var tint: Color = Theme.textSecondary
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(hovering ? Theme.text : tint)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white.opacity(hovering ? 0.1 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.3)
        .onHover { hovering = $0 && isEnabled }
        .help(label)
        .accessibilityLabel(label)
    }
}

struct QRCodeImage: View {
    let payload: String

    var body: some View {
        if let image = steamQRCodeImage(from: payload) {
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .aspectRatio(1, contentMode: .fit)
        } else {
            Color.white
        }
    }
}

struct WidthReader: ViewModifier {
    @Binding var width: CGFloat

    func body(content: Content) -> some View {
        content.background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { width = geo.size.width }
                    .onChange(of: geo.size.width) { _, value in width = value }
            }
        )
    }
}

extension View {
    func readWidth(into width: Binding<CGFloat>) -> some View {
        modifier(WidthReader(width: width))
    }
}
