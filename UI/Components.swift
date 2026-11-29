import SwiftUI
import AppKit

struct Rule: View {
    var color: Color = Theme.rule

    var body: some View {
        Rectangle().fill(color).frame(height: 1)
    }
}

struct Dot: View {
    var filled = true
    var color: Color = Theme.bone

    var body: some View {
        ZStack {
            if filled {
                Circle().fill(color)
            } else {
                Circle().strokeBorder(color, lineWidth: 1)
            }
        }
        .frame(width: 7, height: 7)
    }
}

enum ButtonLook {
    case solid, outline, text, danger
}

struct MistButtonStyle: ButtonStyle {
    var look: ButtonLook
    var large = false

    func makeBody(configuration: Configuration) -> some View {
        MistButtonFace(configuration: configuration, look: look, large: large)
    }
}

extension ButtonStyle where Self == MistButtonStyle {
    static var solid: MistButtonStyle { MistButtonStyle(look: .solid) }
    static var solidLarge: MistButtonStyle { MistButtonStyle(look: .solid, large: true) }
    static var outline: MistButtonStyle { MistButtonStyle(look: .outline) }
    static var outlineLarge: MistButtonStyle { MistButtonStyle(look: .outline, large: true) }
    static var textual: MistButtonStyle { MistButtonStyle(look: .text) }
    static var danger: MistButtonStyle { MistButtonStyle(look: .danger) }
}

private struct MistButtonFace: View {
    let configuration: ButtonStyle.Configuration
    let look: ButtonLook
    let large: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        configuration.label
            .font(Typo.font(large ? 15 : 13, .medium))
            .tracking(-0.1)
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, look == .text ? 0 : (large ? 22 : 14))
            .frame(height: look == .text ? nil : (large ? 44 : 32))
            .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(stroke, lineWidth: 1))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.35)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .onHover { hovering = $0 && isEnabled }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }

    private var foreground: Color {
        switch look {
        case .solid: return Theme.black
        case .outline: return Theme.bone
        case .text: return hovering ? Theme.bone : Theme.ash
        case .danger: return Theme.alert
        }
    }

    private var fill: Color {
        switch look {
        case .solid: return hovering ? Color.white : Theme.bone
        case .outline: return hovering ? Color.white.opacity(0.08) : Color.black.opacity(0.2)
        case .text: return .clear
        case .danger: return hovering ? Theme.alert.opacity(0.12) : .clear
        }
    }

    private var stroke: Color {
        switch look {
        case .solid, .text: return .clear
        case .outline: return Theme.bone.opacity(hovering ? 0.6 : 0.28)
        case .danger: return Theme.alert.opacity(0.45)
        }
    }
}

struct MoreButton<Items: View>: View {
    var large = false
    @ViewBuilder var items: () -> Items
    @State private var hovering = false

    var body: some View {
        Menu(content: items) {
            Text("···")
                .font(Typo.font(large ? 15 : 13, .bold))
                .foregroundStyle(Theme.bone)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: large ? 48 : 36, height: large ? 44 : 32)
        .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(hovering ? Color.white.opacity(0.08) : Color.black.opacity(0.2)))
        .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Theme.bone.opacity(hovering ? 0.6 : 0.28), lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help("More")
    }
}

struct GlyphButton: View {
    let symbol: String
    let label: String
    var tint: Color = Theme.ash
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hovering ? Theme.bone : tint)
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Color.white.opacity(hovering ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.3)
        .onHover { hovering = $0 && isEnabled }
        .help(label)
        .accessibilityLabel(label)
    }
}

struct InlineTabs<Item: Hashable>: View {
    let items: [Item]
    @Binding var selection: Item
    var large = false
    let title: (Item) -> String
    var count: (Item) -> Int? = { _ in nil }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: large ? 28 : 22) {
            ForEach(items, id: \.self) { item in
                InlineTab(title: title(item), count: count(item), selected: item == selection, large: large) {
                    selection = item
                }
            }
        }
    }
}

private struct InlineTab: View {
    let title: String
    let count: Int?
    let selected: Bool
    let large: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(Typo.font(large ? 22 : 15, .medium))
                    .tracking(large ? -0.5 : -0.1)
                if let count {
                    Text("\(count)").textStyle(.meta, selected ? Theme.ash : Theme.smoke)
                }
            }
            .foregroundStyle(selected ? Theme.bone : (hovering ? Theme.ash : Theme.smoke))
            .padding(.bottom, 6)
            .overlay(alignment: .bottom) {
                Rectangle().fill(selected ? Theme.bone : .clear).frame(height: 1.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct BinaryToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 0) {
            segment("Off", active: !isOn) { isOn = false }
            segment("On", active: isOn) { isOn = true }
        }
        .padding(2)
        .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Theme.ruleStrong, lineWidth: 1))
    }

    private func segment(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Typo.font(12, .medium))
                .foregroundStyle(active ? Theme.black : Theme.ash)
                .frame(width: 40, height: 24)
                .background(RoundedRectangle(cornerRadius: 2, style: .continuous).fill(active ? Theme.bone : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct Field: View {
    let placeholder: String
    @Binding var text: String
    var secure = false
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if secure {
                SecureField("", text: $text, prompt: Text(placeholder).foregroundColor(Theme.smoke))
            } else {
                TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Theme.smoke))
            }
        }
        .textFieldStyle(.plain)
        .font(Typo.font(15))
        .foregroundStyle(Theme.bone)
        .autocorrectionDisabled()
        .focused($focused)
        .onSubmit(onSubmit)
        .padding(.horizontal, 12)
        .frame(height: 40)
        .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(focused ? Theme.bone.opacity(0.6) : Theme.ruleStrong, lineWidth: 1))
    }
}

struct ProgressLine: View {
    var value: Double?
    var height: CGFloat = 2
    var tint: Color = Theme.bone

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.14))
                if let value {
                    Rectangle()
                        .fill(tint)
                        .frame(width: geo.size.width * CGFloat(max(0, min(1, value))))
                        .animation(.easeOut(duration: 0.3), value: value)
                } else {
                    TimelineView(.animation) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        let phase = CGFloat(t.truncatingRemainder(dividingBy: 1.4) / 1.4)
                        let segment = geo.size.width * 0.3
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

struct ProgressRing: View {
    let value: Double?

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.18), lineWidth: 2)
            Circle()
                .trim(from: 0, to: CGFloat(value ?? 0.15))
                .stroke(Theme.bone, style: StrokeStyle(lineWidth: 2, lineCap: .butt))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 13, height: 13)
    }
}

struct Spinner: View {
    var body: some View {
        ProgressView().controlSize(.small).tint(Theme.ash)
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
                    Theme.ink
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
    var monogramSize: CGFloat = 28

    var body: some View {
        RemoteImage(urls: game.coverCandidates) {
            ZStack {
                Theme.ink
                Text(game.monogram)
                    .font(Typo.font(monogramSize, .bold))
                    .tracking(-1)
                    .foregroundStyle(Theme.smoke)
            }
        }
    }
}

struct Framed<Content: View>: View {
    var radius: CGFloat = Radius.media
    @ViewBuilder var content: () -> Content

    var body: some View {
        Color.clear
            .overlay { content() }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

struct AccountAvatar: View {
    let url: URL?
    let name: String
    var size: CGFloat = 22

    var body: some View {
        RemoteImage(urls: url.map { [$0] } ?? []) {
            ZStack {
                Theme.ruleStrong
                Text(String(name.prefix(1)).uppercased())
                    .font(Typo.font(size * 0.48, .bold))
                    .foregroundStyle(Theme.bone)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
    }
}

struct Readout: View {
    let label: String
    let value: String
    var action: (() -> Void)? = nil
    @State private var hovering = false

    var body: some View {
        if let action {
            Button(action: action) { content.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(label).textStyle(.meta, hovering ? Theme.bone : Theme.ash).lineLimit(1)
                if action != nil {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(hovering ? Theme.bone : Theme.smoke)
                }
            }
            Text(value)
                .textStyle(.heading, hovering ? Color.white : Theme.bone)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LineRow<Trailing: View>: View {
    let title: String
    var value: String? = nil
    var height: CGFloat = 56
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 20) {
                Text(title)
                    .textStyle(.body)
                    .frame(minWidth: 180, alignment: .leading)
                if let value {
                    Text(value)
                        .textStyle(.meta, Theme.ash)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 16)
                trailing()
            }
            .frame(minHeight: height)
            Rule()
        }
    }
}

extension LineRow where Trailing == EmptyView {
    init(title: String, value: String? = nil, height: CGFloat = 56) {
        self.init(title: title, value: value, height: height) { EmptyView() }
    }
}

struct SectionHead: View {
    let title: String
    var count: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).textStyle(.heading)
                if let count { Text("\(count)").textStyle(.meta, Theme.smoke) }
            }
            Rule(color: Theme.ruleStrong)
        }
    }
}

struct EmptyMessage<Actions: View>: View {
    let title: String
    var message: String? = nil
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).textStyle(.page)
            if let message {
                Text(message).textStyle(.body, Theme.ash).frame(maxWidth: 520, alignment: .leading)
            }
            actions().padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension EmptyMessage where Actions == EmptyView {
    init(title: String, message: String? = nil) {
        self.init(title: title, message: message) { EmptyView() }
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

struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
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
