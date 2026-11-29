import SwiftUI

enum Theme {
    static let black = Color(white: 0)
    static let ink = Color(red: 0x0E / 255, green: 0x0E / 255, blue: 0x0D / 255)
    static let bone = Color(red: 0xED / 255, green: 0xEB / 255, blue: 0xE6 / 255)
    static let ash = Color(red: 0x8E / 255, green: 0x8C / 255, blue: 0x87 / 255)
    static let smoke = Color(red: 0x55 / 255, green: 0x53 / 255, blue: 0x4F / 255)
    static let rule = Color(red: 0x22 / 255, green: 0x21 / 255, blue: 0x1F / 255)
    static let ruleStrong = Color(red: 0x36 / 255, green: 0x35 / 255, blue: 0x32 / 255)
    static let alert = Color(red: 0xE5 / 255, green: 0x54 / 255, blue: 0x4B / 255)
    static let warn = Color(red: 0xD9 / 255, green: 0xA4 / 255, blue: 0x41 / 255)
}

enum Space {
    static let page: CGFloat = 48
    static let row: CGFloat = 76
    static let section: CGFloat = 56
    static let topBar: CGFloat = 56
    static let bottomClearance: CGFloat = 140
}

enum Radius {
    static let control: CGFloat = 3
    static let media: CGFloat = 4
    static let floating: CGFloat = 6
}

enum Typo {
    static let family = "Helvetica Neue"

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(family, size: size).weight(weight)
    }
}

enum TextStyle {
    case stage, page, index, heading, body, meta, label, button, timer

    var font: Font {
        switch self {
        case .stage: return Typo.font(104, .bold)
        case .page: return Typo.font(60, .bold)
        case .index: return Typo.font(34, .medium)
        case .heading: return Typo.font(22, .medium)
        case .body: return Typo.font(15)
        case .meta: return Typo.font(13).monospacedDigit()
        case .label: return Typo.font(12, .medium)
        case .button: return Typo.font(14, .medium)
        case .timer: return Typo.font(96, .light).monospacedDigit()
        }
    }

    var tracking: CGFloat {
        switch self {
        case .stage: return -4.6
        case .page: return -2.4
        case .index: return -1.2
        case .heading: return -0.5
        case .timer: return -3
        case .body, .button: return -0.1
        case .meta, .label: return 0
        }
    }
}

extension View {
    func textStyle(_ style: TextStyle, _ color: Color = Theme.bone) -> some View {
        self.font(style.font).tracking(style.tracking).foregroundStyle(color)
    }
}

enum GlassPreview {
    nonisolated(unsafe) static var fallback = false
}

extension View {
    @ViewBuilder
    func glassSurface<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *), !GlassPreview.fallback {
            self.glassEffect(interactive ? Glass.regular.tint(Color.black.opacity(0.35)).interactive() : Glass.regular.tint(Color.black.opacity(0.35)), in: shape)
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .background(Color.black.opacity(0.35), in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.1), lineWidth: 1))
        }
    }

    @ViewBuilder
    func extendsUnderChrome() -> some View {
        if #available(macOS 26.0, *) {
            self.backgroundExtensionEffect()
        } else {
            self
        }
    }
}

struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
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
        case .custom: return "My Apps"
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

    static func count(_ n: Int) -> String {
        n.formatted(.number.grouping(.automatic))
    }

    static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }
}
