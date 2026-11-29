import SwiftUI
import AppKit

enum ActionKind {
    case primary, secondary, quiet, danger
}

struct ActionButtonStyle: ButtonStyle {
    var kind: ActionKind
    var compact: Bool

    func makeBody(configuration: Configuration) -> some View {
        ActionButtonFace(configuration: configuration, kind: kind, compact: compact)
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    static func action(_ kind: ActionKind, compact: Bool = false) -> ActionButtonStyle {
        ActionButtonStyle(kind: kind, compact: compact)
    }
}

private struct ActionButtonFace: View {
    let configuration: ButtonStyle.Configuration
    let kind: ActionKind
    let compact: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(Theme.font(compact ? 11.5 : 12.5, .medium))
            .labelStyle(TightLabelStyle())
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? 9 : 13)
            .frame(height: compact ? 24 : 30)
            .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(stroke, lineWidth: 1))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.38)
            .onHover { hovering = $0 && isEnabled }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }

    private var foreground: Color {
        switch kind {
        case .primary: return .black
        case .secondary: return Theme.text
        case .quiet: return hovering ? Theme.text : Theme.textSecondary
        case .danger: return Theme.negative
        }
    }

    private var fill: Color {
        let down = configuration.isPressed
        switch kind {
        case .primary: return down ? Color(white: 0.74) : hovering ? Color(white: 0.84) : Color(white: 0.93)
        case .secondary: return down ? Theme.pressed : hovering ? Theme.hover : Theme.raised
        case .quiet: return down ? Theme.pressed : hovering ? Theme.hover : .clear
        case .danger: return down ? Theme.negative.opacity(0.2) : hovering ? Theme.negative.opacity(0.1) : .clear
        }
    }

    private var stroke: Color {
        switch kind {
        case .primary, .quiet: return .clear
        case .secondary: return Theme.lineStrong
        case .danger: return Theme.negative.opacity(0.32)
        }
    }
}

struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 10, weight: .semibold))
            configuration.title
        }
    }
}

struct IconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 28
    var action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(hovering ? Theme.text : Theme.textSecondary)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(hovering ? Theme.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .opacity(isEnabled ? 1 : 0.35)
        .onHover { hovering = $0 && isEnabled }
        .help(label)
        .accessibilityLabel(label)
    }
}

struct MoreMenu<Items: View>: View {
    var label = "More"
    var bordered = true
    @ViewBuilder var items: () -> Items
    @State private var hovering = false

    var body: some View {
        Menu(content: items) {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(Theme.textSecondary)
        .frame(width: 30, height: 30)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(hovering ? Theme.hover : (bordered ? Theme.raised : .clear)))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(bordered ? Theme.lineStrong : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

struct TextLink: View {
    let title: String
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.font(11.5))
                .underline(hovering, color: Theme.textSecondary)
                .foregroundStyle(hovering ? Theme.text : Theme.textSecondary)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
    }
}

struct SearchField: View {
    @Binding var text: String
    var prompt: String
    var width: CGFloat? = 220
    var autofocus = false
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
            TextField("", text: $text, prompt: Text(prompt).foregroundColor(Theme.textTertiary))
                .textFieldStyle(.plain)
                .font(Theme.font(12.5))
                .foregroundStyle(Theme.text)
                .focused($focused)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 9)
        .frame(width: width, height: 28)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(focused ? Theme.textTertiary : Theme.line, lineWidth: 1))
        .onAppear { if autofocus { focused = true } }
    }
}

struct InputField: View {
    let placeholder: String
    @Binding var text: String
    var secure = false
    var monospaced = false
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if secure {
                SecureField("", text: $text, prompt: Text(placeholder).foregroundColor(Theme.textTertiary))
            } else {
                TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Theme.textTertiary))
            }
        }
        .textFieldStyle(.plain)
        .font(monospaced ? Theme.mono(12) : Theme.font(12.5))
        .foregroundStyle(Theme.text)
        .autocorrectionDisabled()
        .focused($focused)
        .onSubmit(onSubmit)
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.raised))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(focused ? Theme.textTertiary : Theme.line, lineWidth: 1))
    }
}

struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.14)) { configuration.isOn.toggle() }
        } label: {
            HStack(spacing: 12) {
                configuration.label
                Spacer(minLength: 0)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn ? Theme.text : Theme.hover)
                        .overlay(Capsule().strokeBorder(configuration.isOn ? .clear : Theme.lineStrong, lineWidth: 1))
                        .frame(width: 28, height: 16)
                    Circle()
                        .fill(configuration.isOn ? Color.black : Theme.textSecondary)
                        .frame(width: 10, height: 10)
                        .padding(.horizontal, 3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }
}

struct ProgressLine: View {
    var value: Double?
    var height: CGFloat = 2
    var tint: Color = Theme.text

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.lineStrong)
                if let value {
                    Rectangle()
                        .fill(tint)
                        .frame(width: geo.size.width * CGFloat(max(0, min(1, value))))
                        .animation(.easeOut(duration: 0.3), value: value)
                } else {
                    TimelineView(.animation) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        let phase = CGFloat(t.truncatingRemainder(dividingBy: 1.4) / 1.4)
                        let segment = geo.size.width * 0.28
                        Rectangle()
                            .fill(tint)
                            .frame(width: segment)
                            .offset(x: -segment + (geo.size.width + segment) * phase)
                    }
                }
            }
        }
        .frame(height: height)
        .clipped()
    }
}

struct Spinner: View {
    var body: some View {
        ProgressView()
            .controlSize(.small)
            .scaleEffect(0.8)
            .frame(width: 16, height: 16)
            .tint(Theme.textSecondary)
    }
}

struct Hairline: View {
    var vertical = false

    var body: some View {
        Rectangle()
            .fill(Theme.line)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

struct SectionLabel: View {
    let title: String
    var count: Int? = nil

    var body: some View {
        HStack(spacing: 7) {
            Text(title.uppercased())
                .font(Theme.font(10.5, .semibold))
                .tracking(0.9)
                .foregroundStyle(Theme.textTertiary)
            if let count {
                Text("\(count)")
                    .font(Theme.digits(10.5, .medium))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }
}

struct Tag: View {
    let text: String
    var tone: Color = Theme.textSecondary

    var body: some View {
        Text(text)
            .font(Theme.font(9.5, .semibold))
            .tracking(0.3)
            .foregroundStyle(tone)
            .padding(.horizontal, 5)
            .frame(height: 16)
            .background(RoundedRectangle(cornerRadius: Theme.radiusTight, style: .continuous).fill(Color.black.opacity(0.78)))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusTight, style: .continuous).strokeBorder(Theme.lineStrong, lineWidth: 1))
    }
}

struct StatusDot: View {
    let color: Color

    var body: some View {
        Circle().fill(color).frame(width: 5, height: 5)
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
    var monogramSize: CGFloat = 20

    var body: some View {
        RemoteImage(urls: game.coverCandidates) { placeholder }
    }

    private var placeholder: some View {
        ZStack {
            Theme.raised
            Text(game.monogram)
                .font(Theme.font(monogramSize, .light))
                .foregroundStyle(Theme.textTertiary)
        }
    }
}

struct FramedImage: View {
    let url: URL?
    var radius: CGFloat = Theme.radiusTight

    var body: some View {
        RemoteImage(urls: url.map { [$0] } ?? []) { Theme.raised }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
    }
}

struct AccountAvatar: View {
    let url: URL?
    let name: String
    var size: CGFloat = 20

    var body: some View {
        RemoteImage(urls: url.map { [$0] } ?? []) {
            ZStack {
                Theme.hover
                Text(String(name.prefix(1)).uppercased())
                    .font(Theme.font(size * 0.5, .semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusTight + 1, style: .continuous))
    }
}

enum TabStripLook {
    case underline, pill
}

struct TabStrip<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    var look: TabStripLook = .underline
    let title: (Item) -> String
    var detail: (Item) -> String? = { _ in nil }

    var body: some View {
        HStack(spacing: look == .pill ? 4 : 22) {
            ForEach(items, id: \.self) { item in
                TabStripItem(title: title(item), detail: detail(item), selected: item == selection, look: look) {
                    selection = item
                }
            }
        }
    }
}

private struct TabStripItem: View {
    let title: String
    let detail: String?
    let selected: Bool
    let look: TabStripLook
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
    }

    @ViewBuilder private var label: some View {
        switch look {
        case .pill:
            HStack(spacing: 5) {
                Text(title).font(Theme.font(12, .medium))
                if let detail { Text(detail).font(Theme.digits(11)).foregroundStyle(Theme.textTertiary) }
            }
            .foregroundStyle(selected ? Theme.text : hovering ? Theme.text : Theme.textSecondary)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(selected ? Theme.hover : hovering ? Theme.raised : .clear))
        case .underline:
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(title).font(Theme.font(12.5, .medium))
                    if let detail { Text(detail).font(Theme.digits(11)).foregroundStyle(Theme.textTertiary) }
                }
                .foregroundStyle(selected ? Theme.text : hovering ? Theme.text : Theme.textSecondary)
                .frame(height: 32)
                Rectangle()
                    .fill(selected ? Theme.text : .clear)
                    .frame(height: 1.5)
            }
            .fixedSize()
        }
    }
}

struct InfoRow<Trailing: View>: View {
    let label: String
    let value: String
    var monospaced = false
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(label)
                .font(Theme.font(12))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 120, alignment: .leading)
            Text(value)
                .font(monospaced ? Theme.mono(11.5) : Theme.font(12.5))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 9)
    }
}

extension InfoRow where Trailing == EmptyView {
    init(label: String, value: String, monospaced: Bool = false) {
        self.init(label: label, value: value, monospaced: monospaced) { EmptyView() }
    }
}

struct EmptyNote: View {
    let title: String
    var message: String? = nil
    var actionTitle: String? = nil
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(Theme.font(13.5, .medium))
                .foregroundStyle(Theme.text)
            if let message {
                Text(message)
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
            if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(.action(.secondary))
                    .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

struct PageHeader<Accessory: View>: View {
    let title: String
    var count: Int? = nil
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(title)
                    .font(Theme.font(20, .semibold))
                    .foregroundStyle(Theme.text)
                if let count {
                    Text("\(count)")
                        .font(Theme.digits(13))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            Spacer(minLength: 12)
            accessory()
        }
        .frame(height: 32)
    }
}

extension PageHeader where Accessory == EmptyView {
    init(title: String, count: Int? = nil) {
        self.init(title: title, count: count) { EmptyView() }
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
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
