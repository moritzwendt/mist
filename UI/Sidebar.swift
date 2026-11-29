import SwiftUI

struct Sidebar: View {
    let destination: Destination
    let scopes: [LibraryScope]
    let counts: [LibraryScope: Int]
    let showStore: Bool
    let showFreeGames: Bool
    let downloads: DownloadSummary?
    let showDownloads: Bool
    let accountName: String?
    let avatarURL: URL?
    let focusedScope: LibraryScope?
    let onSelect: (Destination) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: Theme.titlebarInset)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    group("Library") {
                        ForEach(scopes, id: \.self) { scope in
                            SidebarItem(title: scope.title,
                                        count: counts[scope],
                                        selected: destination == .library(scope),
                                        focused: focusedScope == scope) {
                                onSelect(.library(scope))
                            }
                        }
                    }
                    if showStore || showFreeGames {
                        group("Discover") {
                            if showStore {
                                SidebarItem(title: "Store", selected: destination == .store) { onSelect(.store) }
                            }
                            if showFreeGames {
                                SidebarItem(title: "Free Games", selected: destination == .freeGames) { onSelect(.freeGames) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
            .frame(maxHeight: .infinity)
            if showDownloads {
                SidebarDownloads(summary: downloads, selected: destination == .downloads) { onSelect(.downloads) }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
            }
            Hairline()
            SidebarAccount(name: accountName, avatarURL: avatarURL, selected: destination == .settings) {
                onSelect(.settings)
            }
            .padding(10)
        }
        .frame(width: Theme.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(Theme.surface)
    }

    private func group<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            SectionLabel(title: title)
                .padding(.horizontal, 8)
                .padding(.bottom, 7)
            rows()
        }
    }
}

private struct SidebarItem: View {
    let title: String
    var count: Int? = nil
    let selected: Bool
    var focused = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(Theme.font(12.5, selected ? .medium : .regular))
                    .foregroundStyle(selected || hovering ? Theme.text : Theme.textSecondary)
                Spacer(minLength: 6)
                if let count {
                    Text("\(count)")
                        .font(Theme.digits(11))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(selected ? Theme.hover : hovering ? Theme.raised : .clear))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(focused ? Theme.text : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
    }
}

private struct SidebarDownloads: View {
    let summary: DownloadSummary?
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text("Downloads")
                        .font(Theme.font(12.5, selected ? .medium : .regular))
                        .foregroundStyle(selected || hovering ? Theme.text : Theme.textSecondary)
                    Spacer(minLength: 6)
                    if let summary {
                        if let progress = summary.progress {
                            Text("\(Int(progress * 100))%")
                                .font(Theme.digits(11))
                                .foregroundStyle(Theme.textSecondary)
                        } else {
                            Text("\(summary.count)")
                                .font(Theme.digits(11))
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }
                }
                if let summary, summary.active {
                    ProgressLine(value: summary.progress, height: 2)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(selected ? Theme.hover : hovering ? Theme.raised : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
    }
}

private struct SidebarAccount: View {
    let name: String?
    let avatarURL: URL?
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let name {
                    AccountAvatar(url: avatarURL, name: name, size: 22)
                    Text(name)
                        .font(Theme.font(12.5, .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                } else {
                    Text("Not signed in")
                        .font(Theme.font(12.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 6)
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selected || hovering ? Theme.text : Theme.textTertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(selected ? Theme.hover : hovering ? Theme.raised : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovering = $0 }
        .help("Settings")
    }
}
