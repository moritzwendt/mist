import SwiftUI

struct OverviewTab: View {
    let game: Game
    @ObservedObject var model: GameDetailModel
    let commands: GameCommands
    let onOpenURL: (URL) -> Void
    let onOpenMedia: (Int) -> Void
    @State private var width: CGFloat = 1000

    private var store: StoreDetails? { model.store }
    private var wide: Bool { width >= 900 }

    var body: some View {
        VStack(alignment: .leading, spacing: 56) {
            lead
            if !model.media.isEmpty {
                MediaStrip(items: model.media, onSelect: onOpenMedia)
            }
            if wide {
                HStack(alignment: .top, spacing: 56) {
                    main.frame(maxWidth: .infinity, alignment: .leading)
                    inspector.frame(width: 320)
                }
            } else {
                VStack(alignment: .leading, spacing: 56) {
                    inspector.frame(maxWidth: 560, alignment: .leading)
                    main
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .readWidth(into: $width)
    }

    @ViewBuilder private var lead: some View {
        if let summary = store?.shortDescription.map({ StoreHTML.plain($0) }), !summary.isEmpty {
            Text(summary)
                .font(Typo.font(22))
                .tracking(-0.4)
                .lineSpacing(6)
                .foregroundStyle(Theme.bone)
                .frame(maxWidth: 820, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        } else if model.infoLoading {
            HStack(spacing: 10) {
                Spinner()
                Text("Loading store details").textStyle(.body, Theme.ash)
            }
        } else if game.source == .custom {
            Text("An app you added from your Mac.").textStyle(.heading, Theme.ash)
        } else if store == nil {
            Text("No store details for this game.").textStyle(.heading, Theme.ash)
        }
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 56) {
            if !model.aboutBlocks.isEmpty {
                AboutSection(blocks: model.aboutBlocks, width: max(320, wide ? width - 376 : width))
            }
            if let groups = store?.featureGroups, !groups.isEmpty {
                FeaturesSection(groups: groups)
            }
            if !model.news.isEmpty {
                NewsSection(items: model.news, onOpenURL: onOpenURL)
            }
            if let notes = store?.contentNotes.map({ StoreHTML.plain($0) }), !notes.isEmpty {
                VStack(alignment: .leading, spacing: 18) {
                    SectionHead(title: "Content notice")
                    Text(notes)
                        .textStyle(.body, Theme.ash)
                        .lineSpacing(4)
                        .frame(maxWidth: 760, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 36) {
            if model.browse?.reviewLabel != nil || store?.metacritic?.score != nil || model.players != nil {
                ReceptionPanel(browse: model.browse, metacritic: store?.metacritic, players: model.players,
                               recommendations: store?.recommendations, onOpenURL: onOpenURL)
            }
            facts
            if let tags = model.browse?.tags, !tags.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Tags").textStyle(.meta, Theme.ash)
                    Flow(spacing: 6, lineSpacing: 6) {
                        ForEach(tags, id: \.self) { TagChip(title: $0) }
                    }
                }
            }
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rule(color: Theme.ruleStrong)
            if let developers = store?.developers, !developers.isEmpty {
                FactRow(title: "Developer", value: developers.joined(separator: ", "))
            }
            if let publishers = store?.publishers, !publishers.isEmpty, publishers != store?.developers {
                FactRow(title: "Publisher", value: publishers.joined(separator: ", "))
            }
            if let date = store?.releaseDate {
                FactRow(title: store?.release?.coming_soon == true ? "Coming" : "Released", value: date)
            }
            if let genres = store?.genreNames, !genres.isEmpty { FactRow(title: "Genres", value: genres.joined(separator: ", ")) }
            if let controller = store?.controllerLabel { FactRow(title: "Controller", value: controller) }
            if let languages = store?.languages, !languages.isEmpty {
                FactRow(title: "Languages", value: languageSummary(languages))
                    .help(languages.map { $0.fullAudio ? "\($0.name) (audio)" : $0.name }.joined(separator: ", "))
            }
            if let rating = store?.ageRating { FactRow(title: "Age rating", value: rating) }
            if let dlc = store?.dlc, !dlc.isEmpty { FactRow(title: "DLC", value: "\(dlc.count)") }
            if store?.platforms?.mac == true { FactRow(title: "Mac version", value: "Native build exists") }
            if let proton = model.proton, let tier = proton.tierLabel {
                FactRow(title: "ProtonDB", value: proton.total.map { "\(tier), \(Format.count($0)) reports" } ?? tier)
            }
            if let deck = model.browse?.deckLabel { FactRow(title: "Steam Deck", value: deck) }
            if game.antiCheat != .none { FactRow(title: "Anti-cheat", value: game.antiCheat.rawValue) }
            if let website = store?.website.flatMap(URL.init(string:)), website.scheme?.hasPrefix("http") == true {
                FactRow(title: "Website", value: website.host ?? website.absoluteString) {
                    Button("Open") { onOpenURL(website) }.buttonStyle(.textual)
                }
            }
            if let appid = model.storeAppID, let url = URL(string: "https://store.steampowered.com/app/\(appid)") {
                FactRow(title: "Store page", value: "Steam") {
                    Button("Open") { onOpenURL(url) }.buttonStyle(.textual)
                }
            }
            if game.isInstalled {
                FactRow(title: "Folder", value: (game.installDir as NSString).lastPathComponent) {
                    Button("Show") { commands.reveal(game) }.buttonStyle(.textual)
                }
                .help(game.installDir)
            }
        }
    }

    private func languageSummary(_ languages: [StoreLanguage]) -> String {
        let audio = languages.filter(\.fullAudio).count
        let names = languages.prefix(3).map(\.name).joined(separator: ", ")
        let more = languages.count > 3 ? " and \(languages.count - 3) more" : ""
        return audio > 0 ? "\(names)\(more), \(audio) with audio" : "\(names)\(more)"
    }
}

struct FactRow<Trailing: View>: View {
    let title: String
    let value: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(title)
                    .textStyle(.meta, Theme.ash)
                    .frame(width: 96, alignment: .leading)
                Text(value)
                    .textStyle(.body)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.vertical, 13)
            Rule()
        }
    }
}

extension FactRow where Trailing == EmptyView {
    init(title: String, value: String) {
        self.init(title: title, value: value) { EmptyView() }
    }
}

private struct ReceptionPanel: View {
    let browse: StoreBrowseInfo?
    let metacritic: StoreDetails.Metacritic?
    let players: Int?
    let recommendations: Int?
    let onOpenURL: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if let label = browse?.reviewLabel {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Steam reviews").textStyle(.meta, Theme.ash)
                    Text(label)
                        .textStyle(.index)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if let percent = browse?.percentPositive {
                        ProgressLine(value: Double(percent) / 100, height: 3)
                        HStack {
                            Text("\(percent)% positive").textStyle(.meta, Theme.ash)
                            Spacer()
                            if let count = browse?.reviewCount ?? recommendations {
                                Text("\(Format.count(count)) reviews").textStyle(.meta, Theme.ash)
                            }
                        }
                    }
                }
            }
            HStack(alignment: .top, spacing: 24) {
                if let score = metacritic?.score {
                    Button {
                        if let url = metacritic?.url.flatMap(URL.init(string:)) { onOpenURL(url) }
                    } label: {
                        Readout(label: "Metacritic", value: "\(score)")
                    }
                    .buttonStyle(.plain)
                    .disabled(metacritic?.url == nil)
                }
                if let players {
                    Readout(label: "Playing now", value: Format.count(players))
                }
            }
        }
    }
}

private struct AboutSection: View {
    let blocks: [RichBlock]
    let width: CGFloat
    @State private var expanded = false

    private var shown: [RichBlock] {
        expanded ? blocks : RichLayout.collapsed(blocks, budget: 720, width: min(width, 760))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SectionHead(title: "About")
            RichContent(blocks: shown)
            if shown.count < blocks.count || expanded {
                Button(expanded ? "Show less" : "Show more") {
                    withAnimation(.easeOut(duration: 0.2)) { expanded.toggle() }
                }
                .buttonStyle(.outline)
            }
        }
    }
}

private struct FeaturesSection: View {
    let groups: [FeatureGroup]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SectionHead(title: "Features")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 28, alignment: .topLeading)],
                      alignment: .leading, spacing: 28) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 9) {
                        Text(group.kind.rawValue).textStyle(.meta, Theme.ash)
                        ForEach(group.items, id: \.self) { item in
                            Text(item)
                                .textStyle(.body)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }
}

private struct NewsSection: View {
    let items: [NewsItem]
    let onOpenURL: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "News")
            ForEach(items) { item in
                NewsRow(item: item) { if let url = item.url { onOpenURL(url) } }
            }
        }
    }
}

private struct NewsRow: View {
    let item: NewsItem
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 20) {
                    if let image = item.image {
                        Framed {
                            RemoteImage(urls: [image]) { Theme.ink }
                        }
                        .frame(width: 176, height: 99)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.date.formatted(date: .abbreviated, time: .omitted)).textStyle(.meta, Theme.ash)
                        Text(item.title)
                            .font(Typo.font(17, .medium))
                            .tracking(-0.3)
                            .foregroundStyle(hovering ? Color.white : Theme.bone)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if !item.snippet.isEmpty {
                            Text(item.snippet)
                                .textStyle(.body, Theme.ash)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 18)
                Rule()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .disabled(item.url == nil)
    }
}
