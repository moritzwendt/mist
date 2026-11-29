import Foundation
import SwiftUI

enum RichBlock: Hashable {
    case heading(String)
    case paragraph(AttributedString)
    case bullet(AttributedString)
    case image(URL, aspect: CGFloat?, width: CGFloat?)
    case video(poster: URL, source: URL?, aspect: CGFloat?, width: CGFloat?)
}

enum StoreHTML {
    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = text
        let named = [
            "&nbsp;": " ", "&amp;": "&", "&quot;": "\"", "&apos;": "'", "&#39;": "'", "&lt;": "<", "&gt;": ">",
            "&ndash;": "–", "&mdash;": "—", "&hellip;": "…", "&rsquo;": "’", "&lsquo;": "‘", "&ldquo;": "“",
            "&rdquo;": "”", "&trade;": "™", "&reg;": "®", "&copy;": "©", "&bull;": "•",
        ]
        for (entity, value) in named { result = result.replacingOccurrences(of: entity, with: value) }
        guard result.contains("&#"), let regex = try? NSRegularExpression(pattern: #"&#(x?[0-9a-fA-F]+);"#) else { return result }
        let ns = result as NSString
        var output = ""
        var cursor = 0
        for match in regex.matches(in: result, range: NSRange(location: 0, length: ns.length)) {
            output += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let code = ns.substring(with: match.range(at: 1))
            let value = code.hasPrefix("x") ? UInt32(code.dropFirst(), radix: 16) : UInt32(code)
            if let value, let scalar = Unicode.Scalar(value) {
                output.unicodeScalars.append(scalar)
            } else {
                output += ns.substring(with: match.range)
            }
            cursor = match.range.location + match.range.length
        }
        output += ns.substring(from: cursor)
        return output
    }

    static func plain(_ html: String, keepNewlines: Bool = false) -> String {
        let stripped = html.replacingOccurrences(of: #"<[^>]+>"#, with: keepNewlines ? "" : " ", options: .regularExpression)
        let decoded = decodeEntities(stripped)
        if keepNewlines {
            return decoded.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
        }
        return decoded.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func blocks(_ html: String) -> [RichBlock] {
        guard let regex = try? NSRegularExpression(pattern: #"<(/?)([a-zA-Z0-9]+)([^>]*)>"#) else { return [] }
        let ns = html as NSString
        var builder = BlockBuilder()
        var cursor = 0
        for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            if match.range.location > cursor {
                builder.text(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            }
            cursor = match.range.location + match.range.length
            let closing = ns.substring(with: match.range(at: 1)) == "/"
            let tag = ns.substring(with: match.range(at: 2)).lowercased()
            let attributes = ns.substring(with: match.range(at: 3))
            builder.tag(tag, closing: closing, attributes: attributes)
        }
        if cursor < ns.length { builder.text(ns.substring(from: cursor)) }
        builder.flush()
        return builder.blocks
    }

    static func attribute(_ name: String, in attributes: String) -> String? {
        let pattern = name + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: attributes, range: NSRange(location: 0, length: (attributes as NSString).length)) else { return nil }
        for group in 1...3 where match.range(at: group).location != NSNotFound {
            return decodeEntities((attributes as NSString).substring(with: match.range(at: group)))
        }
        return nil
    }
}

private struct BlockBuilder {
    enum Mode { case paragraph, heading, bullet }

    var blocks: [RichBlock] = []
    var buffer = AttributedString()
    var mode = Mode.paragraph
    var bold = 0
    var italic = 0
    var videoPoster: URL?
    var videoSource: URL?
    var videoSize: (CGFloat?, CGFloat?) = (nil, nil)

    mutating func text(_ raw: String) {
        guard videoPoster == nil else { return }
        let collapsed = StoreHTML.decodeEntities(raw.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression))
        guard !collapsed.isEmpty else { return }
        var run = AttributedString(collapsed)
        if bold > 0 { run.font = Typo.font(15, .semibold) }
        if italic > 0 { run.inlinePresentationIntent = .emphasized }
        buffer += run
    }

    mutating func tag(_ tag: String, closing: Bool, attributes: String) {
        switch tag {
        case "br":
            buffer += AttributedString("\n")
        case "strong", "b":
            bold = max(0, bold + (closing ? -1 : 1))
        case "i", "em":
            italic = max(0, italic + (closing ? -1 : 1))
        case "h1", "h2", "h3", "h4", "h5":
            flush()
            mode = closing ? .paragraph : .heading
        case "li":
            flush()
            mode = closing ? .paragraph : .bullet
        case "p", "div", "ul", "ol", "blockquote":
            flush()
            if closing { mode = .paragraph }
        case "img":
            guard videoPoster == nil, let src = StoreHTML.attribute("src", in: attributes), let url = URL(string: src) else { return }
            flush()
            let size = dimensions(attributes)
            blocks.append(.image(url, aspect: aspect(size), width: size.0))
        case "video":
            if closing {
                if let poster = videoPoster {
                    flush()
                    blocks.append(.video(poster: poster, source: videoSource, aspect: aspect(videoSize), width: videoSize.0))
                }
                videoPoster = nil
                videoSource = nil
            } else {
                flush()
                videoPoster = StoreHTML.attribute("poster", in: attributes).flatMap(URL.init(string:))
                videoSize = dimensions(attributes)
            }
        case "source":
            guard videoPoster != nil, let src = StoreHTML.attribute("src", in: attributes) else { return }
            let type = StoreHTML.attribute("type", in: attributes) ?? ""
            if type.contains("mp4") || src.contains(".mp4") { videoSource = URL(string: src) }
        default:
            break
        }
    }

    mutating func flush() {
        let text = String(buffer.characters)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { buffer = AttributedString() }
        guard !trimmed.isEmpty else { return }
        var content = buffer
        if let start = content.characters.firstIndex(where: { !$0.isWhitespace }),
           let end = content.characters.lastIndex(where: { !$0.isWhitespace }) {
            content = AttributedString(content[start...end])
        }
        switch mode {
        case .heading: blocks.append(.heading(trimmed))
        case .bullet: blocks.append(.bullet(content))
        case .paragraph: blocks.append(.paragraph(content))
        }
    }

    private func dimensions(_ attributes: String) -> (CGFloat?, CGFloat?) {
        let width = StoreHTML.attribute("width", in: attributes).flatMap(Double.init).map { CGFloat($0) }
        let height = StoreHTML.attribute("height", in: attributes).flatMap(Double.init).map { CGFloat($0) }
        return (width, height)
    }

    private func aspect(_ size: (CGFloat?, CGFloat?)) -> CGFloat? {
        guard let width = size.0, let height = size.1, width > 0, height > 0 else { return nil }
        return width / height
    }
}
