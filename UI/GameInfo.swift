import Foundation

extension URL {
    var isWebLink: Bool {
        guard let scheme = scheme?.lowercased(), host?.isEmpty == false else { return false }
        return scheme == "https" || scheme == "http"
    }
}

extension KeyedDecodingContainer {
    func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }

    func lenientString(_ key: Key) -> String? {
        if let value = lenient(String.self, key) { return value }
        if let value = lenient(Int.self, key) { return String(value) }
        if let value = lenient(Double.self, key) { return String(value) }
        return nil
    }

    func lenientInt(_ key: Key) -> Int? {
        if let value = lenient(Int.self, key) { return value }
        if let value = lenient(String.self, key) { return Int(value) }
        if let value = lenient(Double.self, key) { return Int(value) }
        return nil
    }

    func lenientInt64(_ key: Key) -> Int64? {
        if let value = lenient(Int64.self, key) { return value }
        if let value = lenient(String.self, key) { return Int64(value) }
        return nil
    }
}

struct StoreDetails: Decodable {
    struct Category: Decodable, Hashable { let id: Int; let description: String }
    struct Genre: Decodable { let description: String }
    struct Screenshot: Decodable { let id: Int; let path_thumbnail: String?; let path_full: String? }
    struct Movie: Decodable {
        let id: Int
        let name: String?
        let thumbnail: String?
        let hls_h264: String?
        let mp4: [String: String]?
        let highlight: Bool?
    }
    struct Release: Decodable { let coming_soon: Bool?; let date: String? }
    struct Metacritic: Decodable { let score: Int?; let url: String? }
    struct Platforms: Decodable { let windows: Bool?; let mac: Bool?; let linux: Bool? }
    struct Recommendations: Decodable { let total: Int? }
    struct HighlightedAchievement: Decodable { let name: String?; let path: String? }
    struct Achievements: Decodable { let total: Int?; let highlighted: [HighlightedAchievement]? }
    struct Descriptors: Decodable { let notes: String? }

    struct Rating: Decodable {
        let rating: String?
        let descriptors: String?

        private enum CodingKeys: String, CodingKey { case rating, descriptors }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            rating = c.lenientString(.rating)
            descriptors = c.lenientString(.descriptors)
        }
    }

    struct RequirementPair: Decodable {
        let minimum: String?
        let recommended: String?

        private enum CodingKeys: String, CodingKey { case minimum, recommended }

        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: CodingKeys.self) else {
                minimum = nil
                recommended = nil
                return
            }
            minimum = c.lenient(String.self, .minimum)
            recommended = c.lenient(String.self, .recommended)
        }
    }

    let name: String?
    let type: String?
    let requiredAge: Int?
    let isFree: Bool?
    let controllerSupport: String?
    let dlc: [Int]
    let aboutHTML: String?
    let shortDescription: String?
    let languagesHTML: String?
    let website: String?
    let pcRequirements: RequirementPair?
    let developers: [String]
    let publishers: [String]
    let platforms: Platforms?
    let metacritic: Metacritic?
    let categories: [Category]
    let genres: [Genre]
    let screenshots: [Screenshot]
    let movies: [Movie]
    let recommendations: Int?
    let achievements: Achievements?
    let release: Release?
    let contentNotes: String?
    let ratings: [String: Rating]

    private enum CodingKeys: String, CodingKey {
        case name, type, required_age, is_free, controller_support, dlc, about_the_game, short_description
        case supported_languages, website, pc_requirements, developers, publishers, platforms, metacritic
        case categories, genres, screenshots, movies, recommendations, achievements, release_date
        case content_descriptors, ratings
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lenient(String.self, .name)
        type = c.lenient(String.self, .type)
        requiredAge = c.lenientInt(.required_age)
        isFree = c.lenient(Bool.self, .is_free)
        controllerSupport = c.lenient(String.self, .controller_support)
        dlc = c.lenient([Int].self, .dlc) ?? []
        aboutHTML = c.lenient(String.self, .about_the_game)
        shortDescription = c.lenient(String.self, .short_description)
        languagesHTML = c.lenient(String.self, .supported_languages)
        website = c.lenient(String.self, .website)
        pcRequirements = c.lenient(RequirementPair.self, .pc_requirements)
        developers = c.lenient([String].self, .developers) ?? []
        publishers = c.lenient([String].self, .publishers) ?? []
        platforms = c.lenient(Platforms.self, .platforms)
        metacritic = c.lenient(Metacritic.self, .metacritic)
        categories = c.lenient([Category].self, .categories) ?? []
        genres = c.lenient([Genre].self, .genres) ?? []
        screenshots = c.lenient([Screenshot].self, .screenshots) ?? []
        movies = c.lenient([Movie].self, .movies) ?? []
        recommendations = c.lenient(Recommendations.self, .recommendations)?.total
        achievements = c.lenient(Achievements.self, .achievements)
        release = c.lenient(Release.self, .release_date)
        contentNotes = c.lenient(Descriptors.self, .content_descriptors)?.notes
        ratings = c.lenient([String: Rating].self, .ratings) ?? [:]
    }

    var genreNames: [String] { genres.map(\.description) }
    var developerName: String? { developers.first ?? publishers.first }

    var releaseYear: String? {
        guard let date = release?.date, let match = date.range(of: #"\d{4}"#, options: .regularExpression) else { return nil }
        return String(date[match])
    }

    var releaseDate: String? {
        guard let date = release?.date, !date.isEmpty else { return nil }
        return date
    }

    var requirements: SystemRequirements {
        SystemRequirements(
            minimum: pcRequirements?.minimum.flatMap(RequirementSpec.init(html:)),
            recommended: pcRequirements?.recommended.flatMap(RequirementSpec.init(html:))
        )
    }

    var languages: [StoreLanguage] {
        guard let html = languagesHTML else { return [] }
        let head = html.components(separatedBy: "<br>").first ?? html
        return head.components(separatedBy: ",").compactMap { raw in
            let audio = raw.contains("*")
            let name = StoreHTML.plain(raw).replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? nil : StoreLanguage(name: name, fullAudio: audio)
        }
    }

    var ageRating: String? {
        if let pegi = ratings["pegi"]?.rating, !pegi.isEmpty { return "PEGI \(pegi.uppercased())" }
        if let usk = ratings["usk"]?.rating, !usk.isEmpty { return "USK \(usk)" }
        if let esrb = ratings["esrb"]?.rating, !esrb.isEmpty { return "ESRB \(esrb.uppercased())" }
        if let age = requiredAge, age > 0 { return "\(age)+" }
        return nil
    }

    var controllerLabel: String? {
        switch controllerSupport {
        case "full": return "Full support"
        case "partial": return "Partial support"
        default: return nil
        }
    }

    var media: [MediaItem] {
        var items: [MediaItem] = []
        for movie in movies.sorted(by: { ($0.highlight ?? false) && !($1.highlight ?? false) }) {
            guard let thumb = movie.thumbnail.flatMap(URL.init(string:)) else { continue }
            let stream = movie.hls_h264.flatMap(URL.init(string:))
                ?? movie.mp4?["max"].flatMap(URL.init(string:))
                ?? movie.mp4?["480"].flatMap(URL.init(string:))
            guard let stream else { continue }
            items.append(.trailer(id: movie.id, name: movie.name ?? "Trailer", thumbnail: thumb, stream: stream))
        }
        for shot in screenshots {
            guard let full = shot.path_full.flatMap(URL.init(string:)) else { continue }
            let thumb = shot.path_thumbnail.flatMap(URL.init(string:)) ?? full
            items.append(.screenshot(id: shot.id, thumbnail: thumb, full: full))
        }
        return items
    }

    var featureGroups: [FeatureGroup] {
        let players: Set<Int> = [1, 2, 9, 20, 24, 27, 36, 37, 38, 39, 44, 47, 48, 49]
        let controller: Set<Int> = [18, 28, 55, 57, 58, 59, 60]
        var buckets: [FeatureGroup.Kind: [String]] = [:]
        var seen = Set<String>()
        for category in categories where seen.insert(category.description).inserted {
            let kind: FeatureGroup.Kind
            if players.contains(category.id) {
                kind = .players
            } else if controller.contains(category.id) {
                kind = .controller
            } else if (63...90).contains(category.id) {
                kind = .accessibility
            } else {
                kind = .steam
            }
            buckets[kind, default: []].append(category.description)
        }
        return FeatureGroup.Kind.allCases.compactMap { kind in
            guard let items = buckets[kind], !items.isEmpty else { return nil }
            return FeatureGroup(kind: kind, items: items)
        }
    }
}

struct StoreLanguage: Hashable {
    let name: String
    let fullAudio: Bool
}

struct FeatureGroup: Identifiable {
    enum Kind: String, CaseIterable {
        case players = "Players"
        case controller = "Controller"
        case steam = "Steam"
        case accessibility = "Accessibility"
    }

    let kind: Kind
    let items: [String]
    var id: String { kind.rawValue }
}

enum MediaItem: Identifiable, Hashable {
    case trailer(id: Int, name: String, thumbnail: URL, stream: URL)
    case screenshot(id: Int, thumbnail: URL, full: URL)

    var id: String {
        switch self {
        case .trailer(let id, _, _, _): return "t\(id)"
        case .screenshot(let id, _, _): return "s\(id)"
        }
    }

    var thumbnail: URL {
        switch self {
        case .trailer(_, _, let thumb, _): return thumb
        case .screenshot(_, let thumb, _): return thumb
        }
    }

    var isTrailer: Bool {
        if case .trailer = self { return true }
        return false
    }
}

struct RequirementSpec: Equatable {
    var os: String?
    var processor: String?
    var memory: String?
    var graphics: String?
    var directX: String?
    var storage: String?
    var notes: String?

    init?(html: String) {
        let text = html
            .replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"</?(li|ul|p|div)[^>]*>"#, with: "\n", options: .regularExpression)
        for raw in StoreHTML.plain(text, keepNewlines: true).components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon]
                .replacingOccurrences(of: "*", with: "")
                .replacingOccurrences(of: "®", with: "")
                .replacingOccurrences(of: "™", with: "")
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, key.count < 32 else { continue }
            switch key {
            case "os", "os version", "operating system", "system": os = os ?? value
            case "processor", "cpu": processor = processor ?? value
            case "memory", "ram", "system memory": memory = memory ?? value
            case "graphics", "video card", "video", "gpu", "graphics card", "video memory": graphics = graphics ?? value
            case "directx", "direct x", "directx version": directX = directX ?? value
            case "storage", "hard drive", "hard disk space", "hdd", "disk space", "hard disk", "hard drive space", "free disk space":
                storage = storage ?? value
            case "additional notes", "notes", "other requirements", "additional": notes = notes ?? value
            default: continue
            }
        }
        if os == nil && processor == nil && memory == nil && graphics == nil && storage == nil { return nil }
    }

    var memoryGB: Double? { memory.flatMap(SizeParser.gigabytes) }
    var storageBytes: Int64? { storage.flatMap(SizeParser.gigabytes).map { Int64($0 * 1_000_000_000) } }

    var directXVersion: Int? {
        let sources = [directX, graphics].compactMap { $0 }
        for source in sources {
            let pattern = source == directX ? #"(\d+)"# : #"directx\s*(\d+)"#
            if let match = source.lowercased().range(of: pattern, options: .regularExpression) {
                let digits = source.lowercased()[match].filter(\.isNumber)
                if let value = Int(digits.prefix(2)), (7...12).contains(value) { return value }
                if let value = Int(digits.prefix(1)), (7...9).contains(value) { return value }
            }
        }
        return nil
    }

    var videoMemoryGB: Double? {
        guard let graphics else { return nil }
        let lower = graphics.lowercased()
        guard let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*(gb|mb)"#) else { return nil }
        let ns = lower as NSString
        var best: Double?
        for match in regex.matches(in: lower, range: NSRange(location: 0, length: ns.length)) {
            guard let value = Double(ns.substring(with: match.range(at: 1))) else { continue }
            let unit = ns.substring(with: match.range(at: 2))
            let gb = unit == "mb" ? value / 1024 : value
            guard gb <= 32 else { continue }
            best = max(best ?? 0, gb)
        }
        return best
    }
}

struct SystemRequirements {
    let minimum: RequirementSpec?
    let recommended: RequirementSpec?

    var isEmpty: Bool { minimum == nil && recommended == nil }
    var storageBytes: Int64? { recommended?.storageBytes ?? minimum?.storageBytes }
    var directXVersion: Int? { [minimum?.directXVersion, recommended?.directXVersion].compactMap { $0 }.max() }
}

enum SizeParser {
    static func gigabytes(_ text: String) -> Double? {
        let lower = text.lowercased().replacingOccurrences(of: ",", with: ".")
        guard let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*(tb|gb|mb|kb|g|m)\b"#),
              let match = regex.firstMatch(in: lower, range: NSRange(location: 0, length: (lower as NSString).length)) else { return nil }
        let ns = lower as NSString
        guard let value = Double(ns.substring(with: match.range(at: 1))) else { return nil }
        switch ns.substring(with: match.range(at: 2)) {
        case "tb": return value * 1000
        case "gb", "g": return value
        case "mb", "m": return value / 1000
        case "kb": return value / 1_000_000
        default: return nil
        }
    }
}

struct StoreBrowseInfo {
    let reviewLabel: String?
    let percentPositive: Int?
    let reviewCount: Int?
    let tags: [String]
    let deckCategory: Int?

    var deckLabel: String? {
        switch deckCategory {
        case 3: return "Verified"
        case 2: return "Playable"
        case 1: return "Unsupported"
        default: return nil
        }
    }
}

struct ProtonSummary: Decodable {
    let tier: String?
    let trendingTier: String?
    let confidence: String?
    let total: Int?

    var tierLabel: String? { tier.map { $0.prefix(1).uppercased() + $0.dropFirst() } }

    var isPositive: Bool { ["platinum", "gold", "native"].contains(tier ?? "") }
    var isBroken: Bool { tier == "borked" }
}

struct NewsItem: Identifiable {
    let id: String
    let title: String
    let url: URL?
    let date: Date
    let snippet: String
    let image: URL?
}

struct AchievementSchemaEntry {
    let apiname: String
    let name: String
    let description: String
    let icon: URL?
    let iconGray: URL?
    let hidden: Bool
    let percent: Double?
}

struct WorkshopDetails: Identifiable {
    let id: String
    let title: String?
    let preview: URL?
    let sizeBytes: Int64?
    let updated: Date?
    let subscriptions: Int?
}

enum GameInfoService {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.requestCachePolicy = .useProtocolCachePolicy
        return URLSession(configuration: config)
    }()

    private static func get(_ url: URL?) async -> Data? {
        guard let url, let (data, response) = try? await session.data(from: url),
              let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
        return data
    }

    static func storeDetails(appid: String) async -> StoreDetails? {
        var comps = URLComponents(string: "https://store.steampowered.com/api/appdetails")!
        comps.queryItems = [URLQueryItem(name: "appids", value: appid), URLQueryItem(name: "l", value: "english")]
        guard let data = await get(comps.url) else { return nil }
        struct Wrapper: Decodable { let success: Bool; let data: StoreDetails? }
        guard let decoded = try? JSONDecoder().decode([String: Wrapper].self, from: data),
              let wrapper = decoded[appid], wrapper.success else { return nil }
        return wrapper.data
    }

    static func browseInfo(appid: String) async -> StoreBrowseInfo? {
        guard let id = Int(appid) else { return nil }
        let input: [String: Any] = [
            "ids": [["appid": id]],
            "context": ["language": "english", "country_code": "US"],
            "data_request": ["include_tag_count": 15, "include_reviews": true, "include_platforms": true],
        ]
        guard let json = try? JSONSerialization.data(withJSONObject: input),
              let jsonString = String(data: json, encoding: .utf8) else { return nil }
        var comps = URLComponents(string: "https://api.steampowered.com/IStoreBrowseService/GetItems/v1/")!
        comps.queryItems = [URLQueryItem(name: "input_json", value: jsonString)]
        guard let data = await get(comps.url) else { return nil }
        struct Resp: Decodable {
            struct Summary: Decodable { let review_count: Int?; let percent_positive: Int?; let review_score_label: String? }
            struct Reviews: Decodable { let summary_filtered: Summary? }
            struct Tag: Decodable { let tagid: Int }
            struct Platforms: Decodable { let steam_deck_compat_category: Int? }
            struct Item: Decodable { let reviews: Reviews?; let tags: [Tag]?; let platforms: Platforms? }
            struct Inner: Decodable { let store_items: [Item]? }
            let response: Inner?
        }
        guard let item = (try? JSONDecoder().decode(Resp.self, from: data))?.response?.store_items?.first else { return nil }
        let names = await tagNames()
        let summary = item.reviews?.summary_filtered
        return StoreBrowseInfo(
            reviewLabel: summary?.review_score_label,
            percentPositive: summary?.percent_positive,
            reviewCount: summary?.review_count,
            tags: (item.tags ?? []).compactMap { names[$0.tagid] },
            deckCategory: item.platforms?.steam_deck_compat_category
        )
    }

    private static let tagCache = TagCache()

    private actor TagCache {
        var names: [Int: String]?
        func set(_ value: [Int: String]) { names = value }
    }

    private static func tagNames() async -> [Int: String] {
        if let cached = await tagCache.names { return cached }
        guard let data = await get(URL(string: "https://api.steampowered.com/IStoreService/GetTagList/v1/?language=english")) else { return [:] }
        struct Resp: Decodable {
            struct Tag: Decodable { let tagid: Int; let name: String }
            struct Inner: Decodable { let tags: [Tag]? }
            let response: Inner?
        }
        let tags = (try? JSONDecoder().decode(Resp.self, from: data))?.response?.tags ?? []
        let map = Dictionary(tags.map { ($0.tagid, $0.name) }, uniquingKeysWith: { first, _ in first })
        if !map.isEmpty { await tagCache.set(map) }
        return map
    }

    static func proton(appid: String) async -> ProtonSummary? {
        guard let data = await get(URL(string: "https://www.protondb.com/api/v1/reports/summaries/\(appid).json")) else { return nil }
        return try? JSONDecoder().decode(ProtonSummary.self, from: data)
    }

    static func currentPlayers(appid: String) async -> Int? {
        guard let data = await get(URL(string: "https://api.steampowered.com/ISteamUserStats/GetNumberOfCurrentPlayers/v1/?appid=\(appid)")) else { return nil }
        struct Resp: Decodable { struct Inner: Decodable { let player_count: Int?; let result: Int? }; let response: Inner? }
        guard let inner = (try? JSONDecoder().decode(Resp.self, from: data))?.response, inner.result == 1 else { return nil }
        return inner.player_count
    }

    static func news(appid: String) async -> [NewsItem] {
        let events = await eventNews(appid: appid)
        return events.isEmpty ? await feedNews(appid: appid) : events
    }

    private static func eventNews(appid: String) async -> [NewsItem] {
        var comps = URLComponents(string: "https://store.steampowered.com/events/ajaxgetpartnereventspageable/")!
        comps.queryItems = [
            URLQueryItem(name: "clan_accountid", value: "0"),
            URLQueryItem(name: "appid", value: appid),
            URLQueryItem(name: "offset", value: "0"),
            URLQueryItem(name: "count", value: "4"),
            URLQueryItem(name: "l", value: "english"),
        ]
        guard let data = await get(comps.url) else { return [] }
        struct Resp: Decodable {
            struct Body: Decodable { let clanid: String?; let body: String?; let posttime: Int? }
            struct Event: Decodable {
                let gid: String
                let event_name: String?
                let rtime32_start_time: Int?
                let jsondata: String?
                let announcement_body: Body?
                let hidden: Int?
            }
            let events: [Event]?
        }
        struct Meta: Decodable {
            let localized_capsule_image: [String?]?
            let localized_title_image: [String?]?
        }
        let events = (try? JSONDecoder().decode(Resp.self, from: data))?.events ?? []
        return events.compactMap { event in
            guard event.hidden != 1, let title = event.event_name, !title.isEmpty else { return nil }
            let body = event.announcement_body?.body ?? ""
            let meta = event.jsondata.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode(Meta.self, from: $0) }
            let file = (meta?.localized_capsule_image?.first ?? nil) ?? (meta?.localized_title_image?.first ?? nil)
            var image: URL?
            if let file, !file.isEmpty, let clan = event.announcement_body?.clanid {
                image = URL(string: "https://clan.akamai.steamstatic.com/images/\(clan)/\(file)")
            }
            let time = event.rtime32_start_time ?? event.announcement_body?.posttime ?? 0
            return NewsItem(
                id: event.gid,
                title: StoreHTML.decodeEntities(title),
                url: URL(string: "https://store.steampowered.com/news/app/\(appid)/view/\(event.gid)"),
                date: Date(timeIntervalSince1970: TimeInterval(time)),
                snippet: NewsText.snippet(body),
                image: image ?? NewsText.firstImage(body)
            )
        }
    }

    private static func feedNews(appid: String) async -> [NewsItem] {
        var comps = URLComponents(string: "https://api.steampowered.com/ISteamNews/GetNewsForApp/v2/")!
        comps.queryItems = [
            URLQueryItem(name: "appid", value: appid),
            URLQueryItem(name: "count", value: "4"),
            URLQueryItem(name: "maxlength", value: "0"),
            URLQueryItem(name: "feeds", value: "steam_community_announcements"),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let data = await get(comps.url) else { return [] }
        struct Resp: Decodable {
            struct Item: Decodable { let gid: String; let title: String?; let url: String?; let contents: String?; let date: Int? }
            struct Inner: Decodable { let newsitems: [Item]? }
            let appnews: Inner?
        }
        let items = (try? JSONDecoder().decode(Resp.self, from: data))?.appnews?.newsitems ?? []
        return items.compactMap { item in
            guard let title = item.title, !title.isEmpty else { return nil }
            let contents = item.contents ?? ""
            return NewsItem(
                id: item.gid,
                title: StoreHTML.decodeEntities(title),
                url: item.url.flatMap { URL(string: $0) ?? URL(string: $0.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0) },
                date: Date(timeIntervalSince1970: TimeInterval(item.date ?? 0)),
                snippet: NewsText.snippet(contents),
                image: NewsText.firstImage(contents)
            )
        }
    }

    static func achievementSchema(appid: String) async -> [AchievementSchemaEntry] {
        var comps = URLComponents(string: "https://api.steampowered.com/IPlayerService/GetGameAchievements/v1/")!
        comps.queryItems = [URLQueryItem(name: "appid", value: appid), URLQueryItem(name: "language", value: "english")]
        guard let data = await get(comps.url) else { return [] }
        struct Resp: Decodable {
            struct Entry: Decodable {
                let internal_name: String
                let localized_name: String?
                let localized_desc: String?
                let icon: String?
                let icon_gray: String?
                let hidden: Bool?
                let player_percent_unlocked: String?
            }
            struct Inner: Decodable { let achievements: [Entry]? }
            let response: Inner?
        }
        let base = "https://shared.akamai.steamstatic.com/community_assets/images/apps/\(appid)/"
        let entries = (try? JSONDecoder().decode(Resp.self, from: data))?.response?.achievements ?? []
        return entries.map { entry in
            AchievementSchemaEntry(
                apiname: entry.internal_name,
                name: entry.localized_name ?? entry.internal_name,
                description: entry.localized_desc ?? "",
                icon: entry.icon.flatMap { $0.isEmpty ? nil : URL(string: base + $0) },
                iconGray: entry.icon_gray.flatMap { $0.isEmpty ? nil : URL(string: base + $0) },
                hidden: entry.hidden ?? false,
                percent: entry.player_percent_unlocked.flatMap(Double.init)
            )
        }
    }

    static func workshopDetails(ids: [String]) async -> [String: WorkshopDetails] {
        guard !ids.isEmpty, let url = URL(string: "https://api.steampowered.com/ISteamRemoteStorage/GetPublishedFileDetails/v1/") else { return [:] }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "itemcount", value: String(ids.count))]
            + ids.enumerated().map { URLQueryItem(name: "publishedfileids[\($0.offset)]", value: $0.element) }
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return [:] }
        struct Entry: Decodable {
            let id: String
            let result: Int?
            let title: String?
            let preview: String?
            let size: Int64?
            let updated: Int?
            let subscriptions: Int?

            private enum CodingKeys: String, CodingKey {
                case publishedfileid, result, title, preview_url, file_size, time_updated, subscriptions
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                id = c.lenientString(.publishedfileid) ?? ""
                result = c.lenientInt(.result)
                title = c.lenient(String.self, .title)
                preview = c.lenient(String.self, .preview_url)
                size = c.lenientInt64(.file_size)
                updated = c.lenientInt(.time_updated)
                subscriptions = c.lenientInt(.subscriptions)
            }
        }
        struct Resp: Decodable { struct Inner: Decodable { let publishedfiledetails: [Entry]? }; let response: Inner? }
        let entries = (try? JSONDecoder().decode(Resp.self, from: data))?.response?.publishedfiledetails ?? []
        var map: [String: WorkshopDetails] = [:]
        for entry in entries where entry.result == 1 {
            map[entry.id] = WorkshopDetails(
                id: entry.id,
                title: entry.title,
                preview: entry.preview.flatMap(URL.init(string:)),
                sizeBytes: entry.size,
                updated: entry.updated.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                subscriptions: entry.subscriptions
            )
        }
        return map
    }

    static func steamAppID(matching name: String) async -> String? {
        let wanted = normalizedTitle(name)
        guard !wanted.isEmpty, let results = try? await SteamLibraryService.searchStore(query: name) else { return nil }
        return results.first { normalizedTitle($0.name) == wanted }?.appid
    }

    static func normalizedTitle(_ title: String) -> String {
        let stripped = title.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == " " }
        return String(String.UnicodeScalarView(stripped))
            .split(separator: " ")
            .joined(separator: " ")
    }
}

enum NewsText {
    static func snippet(_ contents: String) -> String {
        var text = contents
            .replacingOccurrences(of: #"\[img[^\]]*\][^\[]*\[/img\]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\{STEAM_CLAN_IMAGE\}\S*"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\[previewyoutube[^\]]*\]\[/previewyoutube\]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\[/?[a-zA-Z0-9*]+[^\]]*\]"#, with: " ", options: .regularExpression)
        text = StoreHTML.plain(text)
        text = text.replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > 280 else { return text }
        let cut = text.prefix(280)
        if let space = cut.lastIndex(of: " ") { return String(cut[..<space]) + "…" }
        return String(cut) + "…"
    }

    static func firstImage(_ contents: String) -> URL? {
        let patterns = [
            #"\{STEAM_CLAN_IMAGE\}([^\s\[\]"']+)"#,
            #"(https?://[^\s\[\]"']+\.(?:png|jpe?g|gif|webp))"#,
        ]
        for (index, pattern) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let match = regex.firstMatch(in: contents, range: NSRange(location: 0, length: (contents as NSString).length)) else { continue }
            let value = (contents as NSString).substring(with: match.range(at: 1))
            let full = index == 0 ? "https://clan.akamai.steamstatic.com/images" + (value.hasPrefix("/") ? value : "/" + value) : value
            if let url = URL(string: full), url.isWebLink { return url }
        }
        return nil
    }
}

enum WorkshopBrowser {
    static func fetch(appid: String, sort: WorkshopSort, search: String, page: Int) async throws -> WorkshopPage {
        var comps = URLComponents(string: "https://steamcommunity.com/workshop/browse/")!
        var items = [
            URLQueryItem(name: "appid", value: appid),
            URLQueryItem(name: "section", value: "readytouseitems"),
            URLQueryItem(name: "p", value: String(page)),
        ]
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            items.append(URLQueryItem(name: "browsesort", value: sort.browseSort))
            if sort == .trending {
                items.append(URLQueryItem(name: "actualsort", value: "trend"))
                items.append(URLQueryItem(name: "days", value: "7"))
            }
        } else {
            items.append(URLQueryItem(name: "browsesort", value: "textsearch"))
            items.append(URLQueryItem(name: "searchtext", value: query))
        }
        comps.queryItems = items
        guard let url = comps.url else { throw SteamAuthError(message: "Couldn't load the Workshop.") }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else {
            throw SteamAuthError(message: "Couldn't reach the Steam Workshop.")
        }
        guard let payload = ssrPayload(html) else {
            if http.url?.path.hasSuffix("/workshop") == true || http.url?.path.hasSuffix("/workshop/") == true {
                return WorkshopPage(items: [], total: 0)
            }
            throw SteamAuthError(message: "Couldn't read the Workshop page.")
        }
        guard let listing = findListing(payload),
              let results = listing["results"] as? [Any],
              let resultsData = try? JSONSerialization.data(withJSONObject: results) else {
            return WorkshopPage(items: [], total: 0)
        }
        let decoded = (try? JSONDecoder().decode([WorkshopBrowseItem].self, from: resultsData)) ?? []
        let total = (listing["total_count"] as? NSNumber)?.intValue
        return WorkshopPage(items: decoded, total: total)
    }

    private static func ssrPayload(_ html: String) -> Any? {
        guard let regex = try? NSRegularExpression(pattern: #"<script[^>]*id="valve-ssr-data"[^>]*>(.*?)</script>"#, options: .dotMatchesLineSeparators),
              let match = regex.firstMatch(in: html, range: NSRange(location: 0, length: (html as NSString).length)) else { return nil }
        let body = (html as NSString).substring(with: match.range(at: 1))
        guard let data = body.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private static func findListing(_ node: Any, depth: Int = 0) -> [String: Any]? {
        guard depth < 40 else { return nil }
        if let text = node as? String {
            guard text.contains("total_count"), let first = text.first, first == "{" || first == "[",
                  let data = text.data(using: .utf8), let parsed = try? JSONSerialization.jsonObject(with: data) else { return nil }
            return findListing(parsed, depth: depth + 1)
        }
        if let dict = node as? [String: Any] {
            if dict["total_count"] != nil, dict["results"] is [Any] { return dict }
            for value in dict.values {
                if let found = findListing(value, depth: depth + 1) { return found }
            }
        }
        if let array = node as? [Any] {
            for value in array {
                if let found = findListing(value, depth: depth + 1) { return found }
            }
        }
        return nil
    }
}
