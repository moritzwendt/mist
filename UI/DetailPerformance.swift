import SwiftUI

struct PerformanceTab: View {
    let game: Game
    @ObservedObject var model: GameDetailModel
    let d3dMetalAvailable: Bool

    private var hardware: MacHardware { .current }
    private var requirements: SystemRequirements? { model.store?.requirements }

    var body: some View {
        VStack(alignment: .leading, spacing: 64) {
            if let estimate = model.estimate {
                EstimateHero(estimate: estimate)
                EstimateMatrix(estimate: estimate)
            } else if requirements?.isEmpty == false {
                Text("The listed graphics card is unknown, so there is no frame rate estimate.")
                    .textStyle(.heading, Theme.ash)
            }
            ChecksSection(checks: checks)
            if let requirements, !requirements.isEmpty {
                RequirementsGrid(requirements: requirements, hardware: hardware, estimate: model.estimate,
                                 backend: backend, freeBytes: model.freeBytes, installed: game.isInstalled)
            }
        }
        .frame(maxWidth: 1080, alignment: .leading)
    }

    private var backend: GraphicsBackend {
        PerformanceEstimator.backend(directX: requirements?.directXVersion, d3dMetalAvailable: d3dMetalAvailable)
    }

    private var checks: [CheckItem] {
        var items: [CheckItem] = []
        let minimum = requirements?.minimum
        let recommended = requirements?.recommended
        let effective = model.estimate?.effectiveGPU ?? hardware.gpuScore * backend.efficiency

        let gpuRec = RequirementCheck.gpu(recommended, effective: effective)
        let gpuMin = RequirementCheck.gpu(minimum, effective: effective)
        if gpuRec != .unknown || gpuMin != .unknown {
            items.append(CheckItem(title: "Graphics", detail: tierText(rec: gpuRec, min: gpuMin),
                                   status: combined(rec: gpuRec, min: gpuMin)))
        }

        let cpuRec = RequirementCheck.cpu(recommended, hardware: hardware)
        let cpuMin = RequirementCheck.cpu(minimum, hardware: hardware)
        if cpuRec != .unknown || cpuMin != .unknown {
            items.append(CheckItem(title: "Processor", detail: tierText(rec: cpuRec, min: cpuMin) + " through Rosetta 2",
                                   status: combined(rec: cpuRec, min: cpuMin)))
        }

        let ram = Int(hardware.memoryGB.rounded())
        if let needed = recommended?.memoryGB ?? minimum?.memoryGB {
            let status = RequirementCheck.memory(recommended ?? minimum, hardware: hardware)
            let shared = needed + (recommended?.videoMemoryGB ?? minimum?.videoMemoryGB ?? 2)
            let tight = hardware.memoryGB + 0.5 < shared
            items.append(CheckItem(title: "Memory",
                                   detail: "\(ram) GB shared with graphics, game asks for \(Int(needed.rounded())) GB",
                                   status: status == .fail ? .fail : (tight ? .near : .pass)))
        }

        if game.isInstalled {
            if game.hasKnownSize { items.append(CheckItem(title: "Storage", detail: "Installed, \(game.sizeFormatted) on disk", status: .pass)) }
        } else if let needed = requirements?.storageBytes {
            let free = model.freeBytes
            let detail = free.map { "Needs \(Format.bytes(needed)), \(Format.bytes($0)) free" } ?? "Needs \(Format.bytes(needed))"
            let status: RequirementCheck.Status = free.map { $0 >= needed ? .pass : .fail } ?? .unknown
            items.append(CheckItem(title: "Storage", detail: detail, status: status))
        }

        if let directX = requirements?.directXVersion {
            if directX >= 12 {
                items.append(d3dMetalAvailable
                    ? CheckItem(title: "DirectX 12", detail: "Runs through D3DMetal", status: .pass)
                    : CheckItem(title: "DirectX 12", detail: "Needs Game Porting Toolkit or CrossOver", status: .fail))
            } else {
                items.append(CheckItem(title: "DirectX \(directX)", detail: "Runs through \(backend.label)", status: .pass))
            }
        }

        if game.antiCheat != .none {
            items.append(CheckItem(title: "Anti-cheat", detail: "\(game.antiCheat.rawValue) blocks online play", status: .near))
        }

        if let proton = model.proton, let tier = proton.tierLabel {
            let status: RequirementCheck.Status = proton.isPositive ? .pass : (proton.isBroken ? .fail : .near)
            let reports = proton.total.map { ", \(Format.count($0)) reports" } ?? ""
            items.append(CheckItem(title: "ProtonDB", detail: "\(tier) on Linux\(reports)", status: status))
        }

        if let deck = model.browse?.deckLabel, let category = model.browse?.deckCategory {
            items.append(CheckItem(title: "Steam Deck", detail: deck, status: category == 3 ? .pass : (category == 2 ? .near : .fail)))
        }
        return items
    }

    private func tierText(rec: RequirementCheck.Status, min: RequirementCheck.Status) -> String {
        if rec == .pass { return "Above recommended" }
        if rec == .near { return "Close to recommended" }
        if min == .pass { return "Above minimum" }
        if min == .near { return "Close to minimum" }
        if min == .fail { return "Below minimum" }
        return "Below recommended"
    }

    private func combined(rec: RequirementCheck.Status, min: RequirementCheck.Status) -> RequirementCheck.Status {
        if rec == .pass || (rec == .unknown && min == .pass) { return .pass }
        if min == .fail { return .fail }
        return .near
    }
}

struct CheckItem: Identifiable {
    let title: String
    let detail: String
    let status: RequirementCheck.Status
    var id: String { title }
}

private struct EstimateHero: View {
    let estimate: PerformanceEstimate

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Estimated frame rate").textStyle(.meta, Theme.ash)
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(estimate.headlineRange).textStyle(.stage)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text("fps").textStyle(.index, Theme.ash)
            }
            HStack(alignment: .top, spacing: 24) {
                Readout(label: "Setting", value: estimate.headlineSetting)
                Readout(label: "Renderer", value: estimate.backend.label)
                Readout(label: "Bottleneck", value: limiterText)
                Readout(label: "Data quality", value: estimate.confidence.rawValue)
                if let equivalent = estimate.equivalent {
                    Readout(label: "Comparable GPU", value: equivalent.replacingOccurrences(of: "GeForce ", with: ""))
                        .help("This Mac with \(estimate.backend.label) performs roughly like a \(equivalent)")
                }
            }
            .padding(.top, 8)
        }
    }

    private var limiterText: String {
        switch estimate.limiter {
        case .graphics: return "Graphics"
        case .processor: return "Processor"
        case .memory: return "Memory"
        }
    }
}

private struct EstimateMatrix: View {
    let estimate: PerformanceEstimate

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "By setting")
            Grid(alignment: .leading, horizontalSpacing: 32, verticalSpacing: 0) {
                GridRow {
                    Text("Preset").textStyle(.meta, Theme.ash)
                    ForEach(PerformanceEstimate.Resolution.allCases, id: \.self) { resolution in
                        Text(resolution.rawValue).textStyle(.meta, Theme.ash)
                    }
                }
                .padding(.vertical, 14)
                ForEach(PerformanceEstimate.Preset.allCases.reversed(), id: \.self) { preset in
                    Rule().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        Text(preset.rawValue).textStyle(.body)
                            .frame(width: 120, alignment: .leading)
                        ForEach(PerformanceEstimate.Resolution.allCases, id: \.self) { resolution in
                            let fps = estimate.fps[preset]?[resolution] ?? 0
                            FPSCell(fps: fps, highlighted: preset == estimate.headlinePreset && resolution == estimate.headlineResolution)
                        }
                    }
                    .padding(.vertical, 16)
                }
            }
        }
        .frame(maxWidth: 820, alignment: .leading)
    }
}

private struct FPSCell: View {
    let fps: Double
    let highlighted: Bool

    var body: some View {
        HStack(spacing: 16) {
            Text(PerformanceEstimate.value(fps))
                .textStyle(.heading, highlighted ? Theme.bone : Theme.bone.opacity(0.75))
                .frame(width: 56, alignment: .leading)
            ProgressLine(value: min(1, fps / 120), height: 3, tint: tint)
                .frame(minWidth: 120, maxWidth: 220)
        }
    }

    private var tint: Color {
        if fps >= 55 { return Theme.bone }
        if fps >= 28 { return Theme.ash }
        return Theme.alert
    }
}

private struct ChecksSection: View {
    let checks: [CheckItem]

    var body: some View {
        if !checks.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionHead(title: "Compatibility")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 40, alignment: .topLeading),
                                    GridItem(.flexible(), spacing: 40, alignment: .topLeading)],
                          alignment: .leading, spacing: 0) {
                    ForEach(checks) { check in
                        VStack(spacing: 0) {
                            HStack(alignment: .firstTextBaseline, spacing: 14) {
                                StatusGlyph(status: check.status)
                                Text(check.title)
                                    .textStyle(.body)
                                    .frame(width: 108, alignment: .leading)
                                Text(check.detail)
                                    .textStyle(.meta, Theme.ash)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 15)
                            Rule()
                        }
                    }
                }
            }
            .frame(maxWidth: 1080)
        }
    }
}

struct StatusGlyph: View {
    let status: RequirementCheck.Status

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 16)
            .accessibilityLabel(label)
    }

    private var symbol: String {
        switch status {
        case .pass: return "checkmark"
        case .near: return "exclamationmark.triangle"
        case .fail: return "xmark"
        case .unknown: return "questionmark"
        }
    }

    private var color: Color {
        switch status {
        case .pass: return Theme.bone
        case .near: return Theme.warn
        case .fail: return Theme.alert
        case .unknown: return Theme.smoke
        }
    }

    private var label: String {
        switch status {
        case .pass: return "Meets"
        case .near: return "Close"
        case .fail: return "Below"
        case .unknown: return "Unknown"
        }
    }
}

private struct RequirementsGrid: View {
    let requirements: SystemRequirements
    let hardware: MacHardware
    let estimate: PerformanceEstimate?
    let backend: GraphicsBackend
    let freeBytes: Int64?
    let installed: Bool

    private struct Line: Identifiable {
        let title: String
        let minimum: String?
        let recommended: String?
        let mac: String?
        let status: RequirementCheck.Status?
        var id: String { title }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "System requirements")
            Grid(alignment: .topLeading, horizontalSpacing: 28, verticalSpacing: 0) {
                GridRow {
                    Color.clear.frame(width: 96, height: 1)
                    Text(showsRecommended ? "Minimum" : "Requirement").textStyle(.meta, Theme.ash)
                    if showsRecommended { Text("Recommended").textStyle(.meta, Theme.ash) }
                    Text("This Mac").textStyle(.meta, Theme.ash)
                }
                .padding(.vertical, 14)
                ForEach(lines) { line in
                    Rule().gridCellUnsizedAxes(.horizontal)
                    GridRow {
                        Text(line.title).textStyle(.body)
                            .frame(width: 96, alignment: .leading)
                        cell(showsRecommended ? line.minimum : (line.minimum ?? line.recommended))
                        if showsRecommended { cell(line.recommended) }
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            if let status = line.status { StatusGlyph(status: status) }
                            cell(line.mac, color: Theme.bone)
                        }
                    }
                    .padding(.vertical, 14)
                }
            }
        }
        .frame(maxWidth: 1080, alignment: .leading)
    }

    private var showsRecommended: Bool { requirements.minimum != nil && requirements.recommended != nil }

    private func cell(_ text: String?, color: Color = Theme.ash) -> some View {
        Text(text ?? "")
            .textStyle(.meta, color)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }

    private var lines: [Line] {
        let minimum = requirements.minimum
        let recommended = requirements.recommended
        let effective = estimate?.effectiveGPU ?? hardware.gpuScore * backend.efficiency
        var result: [Line] = []

        func add(_ title: String, _ min: String?, _ rec: String?, mac: String?, status: RequirementCheck.Status?) {
            guard min != nil || rec != nil else { return }
            result.append(Line(title: title, minimum: min, recommended: rec, mac: mac, status: status))
        }

        add("System", minimum?.os, recommended?.os, mac: "\(hardware.osLabel) with Wine", status: nil)
        add("Processor", minimum?.processor, recommended?.processor,
            mac: "\(hardware.chip), \(hardware.cpuCores) cores",
            status: pair(RequirementCheck.cpu(recommended, hardware: hardware), RequirementCheck.cpu(minimum, hardware: hardware)))
        add("Memory", minimum?.memory, recommended?.memory,
            mac: "\(Int(hardware.memoryGB.rounded())) GB unified",
            status: pair(RequirementCheck.memory(recommended, hardware: hardware), RequirementCheck.memory(minimum, hardware: hardware)))
        let gpuMac = estimate?.equivalent.map { "\(hardware.gpuCores) core GPU, about a \($0) through \(backend.label)" }
            ?? "\(hardware.gpuCores) core GPU"
        add("Graphics", minimum?.graphics, recommended?.graphics, mac: gpuMac,
            status: pair(RequirementCheck.gpu(recommended, effective: effective), RequirementCheck.gpu(minimum, effective: effective)))
        add("DirectX", minimum?.directX, recommended?.directX, mac: backend.label, status: nil)
        let storageMac = installed ? "Installed" : freeBytes.map { "\(Format.bytes($0)) free" }
        add("Storage", minimum?.storage, recommended?.storage, mac: storageMac,
            status: installed ? .pass : pair(RequirementCheck.storage(recommended, available: freeBytes),
                                             RequirementCheck.storage(minimum, available: freeBytes)))
        add("Notes", minimum?.notes, recommended?.notes, mac: nil, status: nil)
        return result
    }

    private func pair(_ rec: RequirementCheck.Status, _ min: RequirementCheck.Status) -> RequirementCheck.Status? {
        if rec == .pass || (rec == .unknown && min == .pass) { return .pass }
        if min == .fail { return .fail }
        if rec == .unknown && min == .unknown { return nil }
        return .near
    }
}
