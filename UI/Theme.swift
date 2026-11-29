import SwiftUI

enum Theme {
    static let canvas = Color(white: 0.0)
    static let panel = Color(red: 0x0C / 255, green: 0x0C / 255, blue: 0x0D / 255)
    static let raised = Color(red: 0x15 / 255, green: 0x15 / 255, blue: 0x17 / 255)
    static let line = Color.white.opacity(0.08)
    static let lineStrong = Color.white.opacity(0.14)

    static let text = Color.white.opacity(0.95)
    static let textSecondary = Color.white.opacity(0.62)
    static let textTertiary = Color.white.opacity(0.40)
    static let textQuaternary = Color.white.opacity(0.24)

    static let signal = Color(red: 0xD4 / 255, green: 0xFF / 255, blue: 0x3A / 255)
    static let positive = Color(red: 0x5B / 255, green: 0xD6 / 255, blue: 0x8A / 255)
    static let caution = Color(red: 0xE8 / 255, green: 0xB0 / 255, blue: 0x4B / 255)
    static let negative = Color(red: 0xF0 / 255, green: 0x62 / 255, blue: 0x5A / 255)
}

enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let section: CGFloat = 48
    static let huge: CGFloat = 64

    static let page: CGFloat = 32
    static let capsuleClearance: CGFloat = 120
}

enum Radius {
    static let tag: CGFloat = 3
    static let media: CGFloat = 6
    static let control: CGFloat = 8
    static let floating: CGFloat = 14
}

enum TextStyle {
    case display, title, heading, headline, body, callout, eyebrow, data, timer

    var font: Font {
        switch self {
        case .display: return .system(size: 44, weight: .bold)
        case .title: return .system(size: 28, weight: .bold)
        case .heading: return .system(size: 17, weight: .semibold)
        case .headline: return .system(size: 13, weight: .semibold)
        case .body: return .system(size: 13, weight: .regular)
        case .callout: return .system(size: 12, weight: .regular)
        case .eyebrow: return .system(size: 10.5, weight: .medium, design: .monospaced)
        case .data: return .system(size: 11, weight: .regular, design: .monospaced)
        case .timer: return .system(size: 56, weight: .light, design: .monospaced)
        }
    }

    var tracking: CGFloat {
        switch self {
        case .display: return -1.2
        case .title: return -0.6
        case .heading: return -0.2
        case .eyebrow: return 0.8
        case .timer: return -1
        default: return 0
        }
    }
}

extension View {
    func textStyle(_ style: TextStyle, _ color: Color = Theme.text) -> some View {
        self
            .font(style.font)
            .tracking(style.tracking)
            .foregroundStyle(color)
            .textCase(style == .eyebrow ? .uppercase : nil)
    }
}

enum GlassPreview {
    nonisolated(unsafe) static var fallback = false

    static var isAvailable: Bool {
        if #available(macOS 26.0, *) { return !fallback }
        return false
    }
}

extension View {
    @ViewBuilder
    func glassSurface<S: Shape>(in shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *), !GlassPreview.fallback {
            self.glassEffect(Self.makeGlass(interactive: interactive, tint: tint), in: shape)
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .background(tint ?? .clear, in: shape)
                .overlay(shape.stroke(Theme.lineStrong, lineWidth: 1))
        }
    }

    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *), !GlassPreview.fallback {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent)
            } else {
                self.buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    func extendsUnderSidebar() -> some View {
        if #available(macOS 26.0, *) {
            self.backgroundExtensionEffect()
        } else {
            self
        }
    }

    @available(macOS 26.0, *)
    private static func makeGlass(interactive: Bool, tint: Color?) -> Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}

struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = Space.s
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macOS 26.0, *), !GlassPreview.fallback {
            GlassEffectContainer(spacing: spacing, content: content)
        } else {
            content()
        }
    }
}

extension Game {
    var sourceLabel: String {
        switch source {
        case .steam: return "Steam"
        case .epic: return "Epic"
        case .custom: return "Added manually"
        }
    }

    var coverCandidates: [URL] {
        guard !imageURL.isEmpty, let primary = URL(string: imageURL) else { return [] }
        var urls = [primary]
        if imageURL.contains("library_600x900.jpg"),
           let header = URL(string: imageURL.replacingOccurrences(of: "library_600x900.jpg", with: "header.jpg")) {
            urls.append(header)
        }
        return urls
    }

    var heroCandidates: [URL] {
        guard source == .steam, let hero = URL(string: SteamLibraryService.heroURL(forAppID: id)) else { return [] }
        var urls = [hero]
        if let header = URL(string: SteamLibraryService.coverURL(forAppID: id).replacingOccurrences(of: "library_600x900.jpg", with: "header.jpg")) {
            urls.append(header)
        }
        return urls
    }

    var monogram: String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let letters = words.prefix(2).compactMap(\.first).map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }

    var hasKnownSize: Bool { sizeBytes > 0 }

    var removalVerb: String { source == .custom ? "Remove" : "Uninstall" }

    var statusRank: Int { isInstalled ? 0 : (source == .custom ? 1 : 2) }

    var lastPlayedRank: Date { lastPlayed ?? .distantPast }

    var routeKey: String { "\(source.rawValue):\(id)" }
}

enum Format {
    static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: value)
    }

    static func clock(_ interval: TimeInterval) -> String {
        let s = max(0, Int(interval))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    static func compact(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
        if n >= 1_000 { return String(format: "%.1fk", Double(n) / 1_000) }
        return "\(n)"
    }

    static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }
}
