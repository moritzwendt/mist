import Foundation
import IOKit

struct MacHardware {
    enum Tier: String { case base = "", pro = "Pro", max = "Max", ultra = "Ultra" }

    let chip: String
    let generation: Int?
    let tier: Tier
    let gpuCores: Int
    let performanceCores: Int
    let efficiencyCores: Int
    let memoryBytes: UInt64

    static let current = MacHardware.detect()

    var memoryGB: Double { Double(memoryBytes) / 1_073_741_824 }
    var cpuCores: Int { performanceCores + efficiencyCores }

    var osLabel: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return version.patchVersion > 0
            ? "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
            : "macOS \(version.majorVersion).\(version.minorVersion)"
    }

    var gpuScore: Double {
        let gen = generation ?? 1
        let known: [Int: Double] = [1: 300, 2: 340, 3: 420, 4: 450, 5: 600]
        let perCore = known[gen] ?? (gen > 5 ? 600 * pow(1.15, Double(gen - 5)) : 300)
        var score = perCore * 10 * pow(Double(max(gpuCores, 1)) / 10, 0.93)
        if tier == .ultra { score *= 0.85 }
        return score
    }

    var cpuScore: Double {
        let gen = generation ?? 1
        let known: [Int: Double] = [1: 205, 2: 226, 3: 265, 4: 330, 5: 365]
        let single = known[gen] ?? (gen > 5 ? 365 * pow(1.1, Double(gen - 5)) : 205)
        return single * (performanceCores >= 6 ? 1.08 : 1)
    }

    private static func detect() -> MacHardware {
        let chip = sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        var generation: Int?
        var tier = Tier.base
        if let match = chip.range(of: #"M(\d+)"#, options: .regularExpression) {
            generation = Int(chip[match].dropFirst())
        }
        if chip.contains("Ultra") { tier = .ultra } else if chip.contains("Max") { tier = .max } else if chip.contains("Pro") { tier = .pro }
        let performance = sysctlInt("hw.perflevel0.physicalcpu") ?? 4
        let efficiency = sysctlInt("hw.perflevel1.physicalcpu") ?? 4
        let cores = gpuCoreCount() ?? defaultGPUCores(tier: tier, generation: generation ?? 1)
        return MacHardware(chip: chip, generation: generation, tier: tier, gpuCores: cores,
                           performanceCores: performance, efficiencyCores: efficiency,
                           memoryBytes: ProcessInfo.processInfo.physicalMemory)
    }

    private static func defaultGPUCores(tier: Tier, generation: Int) -> Int {
        switch tier {
        case .base: return generation == 1 ? 8 : 10
        case .pro: return generation == 1 ? 16 : (generation == 2 ? 19 : (generation == 3 ? 18 : 20))
        case .max: return generation == 1 ? 32 : (generation == 2 ? 38 : 40)
        case .ultra: return generation == 1 ? 64 : (generation == 2 ? 76 : 80)
        }
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }

    private static func gpuCoreCount() -> Int? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var service = IOIteratorNext(iterator)
        while service != 0 {
            let property = IORegistryEntryCreateCFProperty(service, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            IOObjectRelease(service)
            if let count = property as? Int, count > 0 { return count }
            service = IOIteratorNext(iterator)
        }
        return nil
    }
}

enum GraphicsBackend {
    case d3dMetal, dxvk, wined3d

    var efficiency: Double {
        switch self {
        case .d3dMetal: return 0.6
        case .dxvk: return 0.45
        case .wined3d: return 0.25
        }
    }

    var label: String {
        switch self {
        case .d3dMetal: return "D3DMetal"
        case .dxvk: return "DXVK"
        case .wined3d: return "Wine OpenGL"
        }
    }
}

enum HardwareCatalog {
    static let gpus: [String: Double] = [
        "8800 gt": 250, "8800 gts": 230, "8800 gtx": 280, "9600 gt": 180, "9800 gt": 260, "9800 gtx": 290,
        "gts 250": 300, "gts 450": 420, "gt 220": 80, "gt 240": 130, "gt 430": 160, "gt 440": 200, "gt 520": 90,
        "gt 610": 90, "gt 620": 100, "gt 630": 160, "gt 640": 280, "gt 710": 110, "gt 730": 230, "gt 740": 400,
        "gt 1030": 1100, "gtx 260": 330, "gtx 275": 400, "gtx 280": 400, "gtx 285": 430, "gtx 295": 600,
        "gtx 460": 700, "gtx 465": 750, "gtx 470": 900, "gtx 480": 1050, "gtx 550 ti": 600, "gtx 560": 850,
        "gtx 560 ti": 950, "gtx 570": 1100, "gtx 580": 1250, "gtx 590": 1600, "gtx 650": 750, "gtx 650 ti": 1050,
        "gtx 660": 1700, "gtx 660 ti": 2000, "gtx 670": 2300, "gtx 680": 2500, "gtx 690": 3500, "gtx 750": 1150,
        "gtx 750 ti": 1350, "gtx 760": 2100, "gtx 770": 2650, "gtx 780": 3200, "gtx 780 ti": 3800, "gtx 950": 1900,
        "gtx 960": 2300, "gtx 970": 3500, "gtx 980": 4200, "gtx 980 ti": 5500, "gtx 1050": 1800, "gtx 1050 ti": 2350,
        "gtx 1060": 4100, "gtx 1070": 6000, "gtx 1070 ti": 6800, "gtx 1080": 7300, "gtx 1080 ti": 9800,
        "gtx 1630": 2300, "gtx 1650": 3500, "gtx 1650 super": 4800, "gtx 1660": 5400, "gtx 1660 super": 6100,
        "gtx 1660 ti": 6300, "rtx 2060": 7600, "rtx 2060 super": 8800, "rtx 2070": 9000, "rtx 2070 super": 10000,
        "rtx 2080": 11000, "rtx 2080 super": 11700, "rtx 2080 ti": 13800, "rtx 3050": 6000, "rtx 3060": 8700,
        "rtx 3060 ti": 11600, "rtx 3070": 13500, "rtx 3070 ti": 14500, "rtx 3080": 17500, "rtx 3080 ti": 19500,
        "rtx 3090": 19800, "rtx 3090 ti": 21500, "rtx 4060": 10600, "rtx 4060 ti": 13500, "rtx 4070": 17800,
        "rtx 4070 super": 20500, "rtx 4070 ti": 22500, "rtx 4070 ti super": 24000, "rtx 4080": 28000,
        "rtx 4080 super": 28500, "rtx 4090": 36000, "rtx 5050": 9500, "rtx 5060": 13000, "rtx 5060 ti": 15500,
        "rtx 5070": 22500, "rtx 5070 ti": 27500, "rtx 5080": 32000, "rtx 5090": 48000,
        "hd 4850": 300, "hd 4870": 350, "hd 5450": 60, "hd 5570": 200, "hd 5670": 250, "hd 5750": 400,
        "hd 5770": 450, "hd 5850": 650, "hd 5870": 750, "hd 6450": 80, "hd 6570": 250, "hd 6670": 320,
        "hd 6750": 420, "hd 6770": 470, "hd 6790": 550, "hd 6850": 650, "hd 6870": 750, "hd 6950": 900,
        "hd 6970": 1000, "hd 7570": 300, "hd 7730": 400, "hd 7750": 700, "hd 7770": 950, "hd 7790": 1250,
        "hd 7850": 1700, "hd 7870": 2000, "hd 7950": 2300, "hd 7970": 2700, "hd 8570": 350, "hd 8670": 400,
        "r7 240": 400, "r7 250": 550, "r7 260": 1100, "r7 260x": 1250, "r7 265": 1700, "r7 360": 1250,
        "r7 370": 1900, "r9 270": 1850, "r9 270x": 2000, "r9 280": 2300, "r9 280x": 2700, "r9 285": 2500,
        "r9 290": 3500, "r9 290x": 3800, "r9 380": 2700, "r9 380x": 2900, "r9 390": 3900, "r9 390x": 4200,
        "r9 fury": 5000, "r9 fury x": 5400, "r9 nano": 4900, "rx 460": 1700, "rx 470": 3600, "rx 480": 4100,
        "rx 550": 1150, "rx 560": 1900, "rx 570": 3900, "rx 580": 4400, "rx 590": 4800, "vega 56": 6500,
        "vega 64": 7200, "radeon vii": 8700, "vega 7": 1100, "vega 8": 1000, "vega 11": 1300, "rx 5300": 3800,
        "rx 5500": 4500, "rx 5500 xt": 4800, "rx 5600": 6800, "rx 5600 xt": 7400, "rx 5700": 8300,
        "rx 5700 xt": 9000, "rx 6400": 3400, "rx 6500": 4500, "rx 6500 xt": 4500, "rx 6600": 8000,
        "rx 6600 xt": 9300, "rx 6650 xt": 9800, "rx 6700": 11000, "rx 6700 xt": 12500, "rx 6750 xt": 13000,
        "rx 6800": 16000, "rx 6800 xt": 18500, "rx 6900 xt": 20000, "rx 6950 xt": 21500, "rx 7600": 10800,
        "rx 7600 xt": 11000, "rx 7700 xt": 17000, "rx 7800 xt": 20000, "rx 7900 gre": 21500, "rx 7900 xt": 26000,
        "rx 7900 xtx": 30000, "rx 9060 xt": 15000, "rx 9070": 25000, "rx 9070 xt": 29000, "680m": 2500,
        "780m": 2900, "880m": 3200, "890m": 3600,
        "intel hd": 250, "intel hd 2000": 80, "intel hd 2500": 110, "intel hd 3000": 130, "intel hd 4000": 230,
        "intel hd 4400": 300, "intel hd 4600": 340, "intel hd 5000": 330, "intel hd 5500": 340, "intel hd 6000": 380,
        "intel hd 520": 400, "intel hd 530": 420, "intel hd 620": 430, "intel hd 630": 450, "intel uhd 620": 430,
        "intel uhd 630": 450, "intel uhd 730": 500, "intel uhd 770": 600, "iris plus": 800, "iris pro": 650,
        "iris xe": 1500, "arc a310": 2200, "arc a380": 3200, "arc a580": 7800, "arc a750": 8600, "arc a770": 9300,
        "arc b570": 9500, "arc b580": 10800,
    ]

    static let landmarks: [(String, Double)] = [
        ("GeForce GT 1030", 1100), ("GeForce GTX 750 Ti", 1350), ("GeForce GTX 960", 2300),
        ("GeForce GTX 1050 Ti", 2350), ("GeForce GTX 970", 3500), ("GeForce GTX 1650", 3500),
        ("GeForce GTX 1060", 4100), ("GeForce GTX 1660 Ti", 6300), ("GeForce GTX 1070", 6000),
        ("GeForce GTX 1080", 7300), ("GeForce RTX 2060", 7600), ("GeForce RTX 3060", 8700),
        ("GeForce RTX 2070 Super", 10000), ("GeForce RTX 4060", 10600), ("GeForce RTX 3060 Ti", 11600),
        ("GeForce RTX 3070", 13500), ("GeForce RTX 4060 Ti", 13500), ("GeForce RTX 3080", 17500),
        ("GeForce RTX 4070", 17800), ("GeForce RTX 4070 Ti", 22500), ("GeForce RTX 4080", 28000),
        ("GeForce RTX 4090", 36000), ("GeForce RTX 5090", 48000),
    ]

    static func landmark(for score: Double) -> String? {
        guard score > 0 else { return nil }
        return landmarks.min { abs(log($0.1 / score)) < abs(log($1.1 / score)) }?.0
    }

    static func gpuScore(_ text: String) -> Double? {
        let scores = Array(Set(gpuKeys(text))).compactMap { gpus[$0] }.sorted()
        guard !scores.isEmpty else { return nil }
        if scores.count % 2 == 1 { return scores[scores.count / 2] }
        return (scores[scores.count / 2 - 1] + scores[scores.count / 2]) / 2
    }

    static func gpuKeys(_ text: String) -> [String] {
        let lower = " " + text.lowercased()
            .replacingOccurrences(of: "™", with: "")
            .replacingOccurrences(of: "®", with: "")
            .replacingOccurrences(of: "-", with: " ") + " "
        var keys: [String] = []
        func scan(_ pattern: String, _ build: ([String]) -> String?) {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
            let ns = lower as NSString
            for match in regex.matches(in: lower, range: NSRange(location: 0, length: ns.length)) {
                let groups = (1..<match.numberOfRanges).map { index -> String in
                    let range = match.range(at: index)
                    return range.location == NSNotFound ? "" : ns.substring(with: range).trimmingCharacters(in: .whitespaces)
                }
                if let key = build(groups) { keys.append(key) }
            }
        }
        scan(#"\b(gtx|rtx|gts|gt)\s*(\d{3,4})(?:\s*(ti|super))?(?:\s*(super))?\b"#) { g in
            [g[0] + " " + g[1], g[2], g[3]].filter { !$0.isEmpty }.joined(separator: " ")
        }
        scan(#"\b(\d{4})\s*(gtx|gts|gt)\b"#) { g in "\(g[0]) \(g[1])" }
        scan(#"\brx\s*(vega\s*)?(\d{2,4})(?:\s*(xtx|xt|gre))?\b"#) { g in
            g[0].isEmpty ? (["rx " + g[1], g[2]].filter { !$0.isEmpty }.joined(separator: " ")) : "vega \(g[1])"
        }
        scan(#"\bvega\s*(56|64|7|8|11)\b"#) { g in "vega \(g[0])" }
        scan(#"\bradeon\s*vii\b"#) { _ in "radeon vii" }
        scan(#"\br([79])\s*(\d{3})\s*(x)?\b"#) { g in "r\(g[0]) \(g[1])\(g[2])" }
        scan(#"\br9\s*(fury|nano)(?:\s*(x))?\b"#) { g in ["r9 " + g[0], g[1]].filter { !$0.isEmpty }.joined(separator: " ") }
        scan(#"(?<!intel\s)(?<!intel)\bhd\s*(\d{4})\b"#) { g in "hd \(g[0])" }
        scan(#"\bintel\s*(?:\w+\s*)?(uhd|hd)\s*(?:graphics\s*)?(\d{3,4})\b"#) { g in "intel \(g[0]) \(g[1])" }
        scan(#"\b(uhd|hd)\s*graphics\s*(\d{3,4})\b"#) { g in "intel \(g[0]) \(g[1])" }
        scan(#"\bintel\s*(?:hd|uhd)\s*graphics\b(?!\s*\d)"#) { _ in "intel hd" }
        scan(#"\biris\s*(xe|plus|pro)\b"#) { g in "iris \(g[0])" }
        scan(#"\barc\s*([ab]\d{3})\b"#) { g in "arc \(g[0])" }
        scan(#"\b(\d{3}m)\b"#) { g in g[0] }
        return keys
    }

    static func cpuScore(_ text: String) -> Double? {
        let lower = text.lowercased().replacingOccurrences(of: "™", with: "").replacingOccurrences(of: "®", with: "")
        var scores: [Double] = []
        func each(_ pattern: String, _ body: ([String]) -> Double?) {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
            let ns = lower as NSString
            for match in regex.matches(in: lower, range: NSRange(location: 0, length: ns.length)) {
                let groups = (1..<match.numberOfRanges).map { index -> String in
                    let range = match.range(at: index)
                    return range.location == NSNotFound ? "" : ns.substring(with: range)
                }
                if let score = body(groups) { scores.append(score) }
            }
        }
        each(#"\bi([3579])\s*-?\s*(\d{3,5})([a-z]{0,2})\b"#) { g in
            guard let tier = Int(g[0]), let model = Int(g[1]) else { return nil }
            let digits = g[1]
            let generation = digits.count == 5 ? (model / 1000) : (digits.count == 4 ? model / 1000 : 1)
            return intelScore(tier: tier, generation: generation) * (g[2].contains("k") ? 1.05 : 1)
        }
        each(#"core\s*ultra\s*([579])"#) { _ in 230 }
        each(#"ryzen\s*([3579])\s*(?:pro\s*)?(\d)(\d{3})\s*(x3d)?"#) { g in
            guard let tier = Int(g[0]), let series = Int(g[1]) else { return nil }
            return ryzenScore(tier: tier, series: series) * (g[3].isEmpty ? 1 : 1.08)
        }
        each(#"\bfx\s*-?\s*(\d)\d{3}"#) { g in
            switch g[0] { case "4": return 60; case "6": return 65; case "8": return 70; case "9": return 78; default: return 62 }
        }
        each(#"phenom\s*(?:ii)?\s*x(\d)"#) { g in g[0] == "6" ? 60 : 55 }
        each(#"\bathlon"#) { _ in 45 }
        each(#"\ba(8|10|12)\s*-\s*\d{4}"#) { _ in 55 }
        each(#"core\s*2\s*(duo|quad)"#) { g in g[0] == "quad" ? 45 : 40 }
        each(#"\b(pentium|celeron)"#) { _ in 50 }
        if scores.isEmpty {
            each(#"(\d(?:\.\d+)?)\s*ghz"#) { g in
                guard let ghz = Double(g[0]) else { return nil }
                let quad = lower.contains("quad") || lower.contains("4 core") || lower.contains("4-core")
                return ghz * (quad ? 23 : 20)
            }
        }
        return scores.max()
    }

    private static func intelScore(tier: Int, generation: Int) -> Double {
        let table: [Int: [Int: Double]] = [
            1: [3: 60, 5: 68, 7: 75],
            2: [3: 70, 5: 78, 7: 85],
            3: [3: 75, 5: 85, 7: 92],
            4: [3: 85, 5: 100, 7: 110],
            5: [3: 88, 5: 104, 7: 114],
            6: [3: 100, 5: 115, 7: 125],
            7: [3: 104, 5: 118, 7: 128],
            8: [3: 110, 5: 120, 7: 135, 9: 145],
            9: [3: 112, 5: 124, 7: 138, 9: 148],
            10: [3: 115, 5: 125, 7: 140, 9: 150],
            11: [3: 140, 5: 150, 7: 160, 9: 165],
            12: [3: 165, 5: 180, 7: 195, 9: 205],
            13: [3: 170, 5: 200, 7: 215, 9: 230],
            14: [3: 172, 5: 202, 7: 218, 9: 232],
        ]
        let row = table[min(max(generation, 1), 14)] ?? [:]
        return row[tier] ?? row.values.max() ?? 100
    }

    private static func ryzenScore(tier: Int, series: Int) -> Double {
        let base: Double
        switch series {
        case 1: base = 95
        case 2: base = 100
        case 3: base = 125
        case 4: base = 140
        case 5: base = 155
        case 7: base = 190
        case 8: base = 195
        case 9: base = 220
        default: base = 100
        }
        let step: Double = tier == 3 ? -5 : (tier == 5 ? 0 : (tier == 7 ? 5 : 10))
        return base + step
    }
}

struct PerformanceEstimate {
    enum Preset: String, CaseIterable { case low = "Low", medium = "Medium", high = "High" }
    enum Resolution: String, CaseIterable { case p1080 = "1080p", p1440 = "1440p" }
    enum Confidence: String { case high = "Good", medium = "Fair", low = "Rough" }
    enum Limiter { case graphics, processor, memory }

    let fps: [Preset: [Resolution: Double]]
    let headlinePreset: Preset
    let headlineResolution: Resolution
    let confidence: Confidence
    let limiter: Limiter
    let effectiveGPU: Double
    let equivalent: String?
    let backend: GraphicsBackend

    var headlineFPS: Double { fps[headlinePreset]?[headlineResolution] ?? 0 }

    var headlineRange: String { Self.range(headlineFPS, confidence: confidence) }
    var headlineSetting: String { "\(headlineResolution.rawValue) \(headlinePreset.rawValue)" }

    static func range(_ fps: Double, confidence: Confidence) -> String {
        if fps >= 120 { return "120+" }
        let spread = confidence == .low ? 0.25 : 0.15
        let lower = max(5, (fps * (1 - spread) / 5).rounded() * 5)
        let upper = max(lower + 5, (fps * (1 + spread) / 5).rounded() * 5)
        if upper >= 120 { return "\(Int(lower))+" }
        return "\(Int(lower)) to \(Int(upper))"
    }

    static func value(_ fps: Double) -> String {
        fps >= 120 ? "120+" : "\(Int((fps / 5).rounded() * 5))"
    }
}

enum PerformanceEstimator {
    static func backend(directX: Int?, d3dMetalAvailable: Bool) -> GraphicsBackend {
        if let directX, directX <= 9 { return .wined3d }
        if d3dMetalAvailable { return .d3dMetal }
        return DXVKManager.isBundled ? .dxvk : .wined3d
    }

    static func estimate(requirements: SystemRequirements, hardware: MacHardware, backend: GraphicsBackend,
                         proton: ProtonSummary?) -> PerformanceEstimate? {
        let minGPU = requirements.minimum?.graphics.flatMap(HardwareCatalog.gpuScore) ?? vramFallback(requirements.minimum)
        let recGPU = requirements.recommended?.graphics.flatMap(HardwareCatalog.gpuScore) ?? vramFallback(requirements.recommended)
        guard minGPU != nil || recGPU != nil else { return nil }

        let effective = hardware.gpuScore * backend.efficiency
        var low: Double
        var high: Double
        if let minGPU, let recGPU, recGPU > minGPU {
            low = 30 * pow(effective / minGPU, 0.9)
            high = 60 * pow(effective / recGPU, 0.9)
            low = max(low, high * 1.3)
        } else if let minGPU {
            low = 30 * pow(effective / minGPU, 0.9)
            high = low / 1.9
        } else if let recGPU {
            high = 60 * pow(effective / recGPU, 0.9)
            low = high * 1.9
        } else {
            return nil
        }
        let medium = sqrt(low * high)

        let macCPU = hardware.cpuScore * 0.65
        let minCPU = requirements.minimum?.processor.flatMap(HardwareCatalog.cpuScore)
        let recCPU = requirements.recommended?.processor.flatMap(HardwareCatalog.cpuScore)
        var cpuCap = Double.infinity
        if let recCPU {
            cpuCap = 75 * macCPU / recCPU
        } else if let minCPU {
            cpuCap = 40 * macCPU / minCPU
        }

        var memoryFactor = 1.0
        let neededRAM = requirements.recommended?.memoryGB ?? requirements.minimum?.memoryGB
        let neededVRAM = requirements.recommended?.videoMemoryGB ?? requirements.minimum?.videoMemoryGB ?? 2
        if let minRAM = requirements.minimum?.memoryGB, hardware.memoryGB + 0.5 < minRAM {
            memoryFactor = 0.6
        } else if let neededRAM, hardware.memoryGB + 0.5 < neededRAM + neededVRAM {
            memoryFactor = 0.85
        }

        let gpuLimited: [PerformanceEstimate.Preset: Double] = [.low: low, .medium: medium, .high: high]
        var table: [PerformanceEstimate.Preset: [PerformanceEstimate.Resolution: Double]] = [:]
        var cpuBound = false
        for (preset, value) in gpuLimited {
            var row: [PerformanceEstimate.Resolution: Double] = [:]
            for resolution in PerformanceEstimate.Resolution.allCases {
                let scaled = resolution == .p1440 ? value * 0.62 : value
                if scaled > cpuCap { cpuBound = true }
                row[resolution] = max(1, min(scaled, cpuCap) * memoryFactor)
            }
            table[preset] = row
        }

        let order: [(PerformanceEstimate.Preset, PerformanceEstimate.Resolution)] = [
            (.high, .p1440), (.high, .p1080), (.medium, .p1440), (.medium, .p1080), (.low, .p1080),
        ]
        let pick = order.first { (table[$0.0]?[$0.1] ?? 0) >= 60 }
            ?? order.first { (table[$0.0]?[$0.1] ?? 0) >= 30 }
            ?? (.low, .p1080)

        var points = (minGPU != nil ? 1 : 0) + (recGPU != nil ? 1 : 0)
        if requirements.minimum?.graphics.flatMap(HardwareCatalog.gpuScore) == nil
            && requirements.recommended?.graphics.flatMap(HardwareCatalog.gpuScore) == nil { points = 0 }
        if let proton {
            if proton.isPositive { points += 1 }
            if proton.isBroken { points -= 2 }
        }
        let confidence: PerformanceEstimate.Confidence = points >= 3 ? .high : (points == 2 ? .medium : .low)
        let limiter: PerformanceEstimate.Limiter = memoryFactor < 1 ? .memory : (cpuBound ? .processor : .graphics)

        return PerformanceEstimate(fps: table, headlinePreset: pick.0, headlineResolution: pick.1, confidence: confidence,
                                   limiter: limiter, effectiveGPU: effective,
                                   equivalent: HardwareCatalog.landmark(for: effective), backend: backend)
    }

    private static func vramFallback(_ spec: RequirementSpec?) -> Double? {
        guard let spec else { return nil }
        if let vram = spec.videoMemoryGB {
            switch vram {
            case ..<1.5: return 900
            case ..<2.5: return 1800
            case ..<3.5: return 2600
            case ..<5: return 3300
            case ..<7: return 4200
            case ..<9: return 6000
            default: return 8000
            }
        }
        if let directX = spec.directXVersion, spec.graphics != nil {
            return directX <= 9 ? 500 : (directX <= 10 ? 800 : nil)
        }
        return nil
    }
}

enum RequirementCheck {
    enum Status { case pass, near, fail, unknown }

    static func gpu(_ spec: RequirementSpec?, effective: Double) -> Status {
        guard let score = spec?.graphics.flatMap(HardwareCatalog.gpuScore) else { return .unknown }
        if effective >= score { return .pass }
        return effective >= score * 0.8 ? .near : .fail
    }

    static func cpu(_ spec: RequirementSpec?, hardware: MacHardware) -> Status {
        guard let score = spec?.processor.flatMap(HardwareCatalog.cpuScore) else { return .unknown }
        let mac = hardware.cpuScore * 0.65
        if mac >= score { return .pass }
        return mac >= score * 0.8 ? .near : .fail
    }

    static func memory(_ spec: RequirementSpec?, hardware: MacHardware) -> Status {
        guard let needed = spec?.memoryGB else { return .unknown }
        return hardware.memoryGB + 0.5 >= needed ? .pass : .fail
    }

    static func storage(_ spec: RequirementSpec?, available: Int64?) -> Status {
        guard let needed = spec?.storageBytes, let available else { return .unknown }
        return available >= needed ? .pass : .fail
    }
}
