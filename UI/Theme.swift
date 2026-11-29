import SwiftUI

enum Theme {
    static let canvas = Color(white: 0.0)
    static let surface = Color(white: 0.035)
    static let raised = Color(white: 0.068)
    static let hover = Color(white: 0.10)
    static let pressed = Color(white: 0.135)
    static let line = Color(white: 0.11)
    static let lineStrong = Color(white: 0.19)

    static let text = Color(white: 0.93)
    static let textSecondary = Color(white: 0.58)
    static let textTertiary = Color(white: 0.37)

    static let positive = Color(red: 0.38, green: 0.80, blue: 0.53)
    static let caution = Color(red: 0.92, green: 0.71, blue: 0.34)
    static let negative = Color(red: 0.94, green: 0.42, blue: 0.38)

    static let radius: CGFloat = 4
    static let radiusTight: CGFloat = 2

    static let sidebarWidth: CGFloat = 208
    static let titlebarInset: CGFloat = 40
    static let pagePadding: CGFloat = 28

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func digits(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }
}

extension Game {
    var sourceLabel: String {
        switch source {
        case .steam: return "Steam"
        case .epic: return "Epic"
        case .custom: return "App"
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

    var monogram: String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let letters = words.prefix(2).compactMap(\.first).map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }

    var hasKnownSize: Bool { sizeBytes > 0 }

    var removalVerb: String { source == .custom ? "Remove" : "Uninstall" }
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
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return f.localizedString(for: date, relativeTo: Date())
    }
}
