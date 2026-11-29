import SwiftUI

struct SidebarView: View {
    @Binding var selection: Destination?
    let scopes: [LibraryScope]
    let counts: [LibraryScope: Int]
    let showStore: Bool
    let showFreeGames: Bool
    let accountName: String?
    let avatarURL: URL?
    let onOpenSettings: () -> Void

    private var libraryScopes: [LibraryScope] { scopes.filter { !$0.isSource } }
    private var sourceScopes: [LibraryScope] { scopes.filter(\.isSource) }

    var body: some View {
        List(selection: $selection) {
            Section {
                ForEach(libraryScopes, id: \.self, content: row)
            } header: {
                header("Library")
            }
            if !sourceScopes.isEmpty {
                Section {
                    ForEach(sourceScopes, id: \.self, content: row)
                } header: {
                    header("Sources")
                }
            }
            if showStore || showFreeGames {
                Section {
                    if showStore {
                        Label("Store", systemImage: "bag")
                            .tag(Destination.store)
                    }
                    if showFreeGames {
                        Label("Free Games", systemImage: "gift")
                            .tag(Destination.freeGames)
                    }
                } header: {
                    header("Discover")
                }
            }
        }
        .listStyle(.sidebar)
        .listItemTint(.monochrome)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            AccountFooter(name: accountName, avatarURL: avatarURL, action: onOpenSettings)
        }
    }

    private func row(_ scope: LibraryScope) -> some View {
        Label(scope.title, systemImage: scope.symbol)
            .badge(counts[scope] ?? 0)
            .tag(Destination.library(scope))
    }

    private func header(_ title: String) -> some View {
        Text(title).textStyle(.eyebrow, Theme.textTertiary)
    }
}

private struct AccountFooter: View {
    let name: String?
    let avatarURL: URL?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                if let name {
                    AccountAvatar(url: avatarURL, name: name, size: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).textStyle(.headline).lineLimit(1)
                        Text("Settings").textStyle(.data, Theme.textTertiary)
                    }
                } else {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 26, height: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Not signed in").textStyle(.headline, Theme.textSecondary)
                        Text("Settings").textStyle(.data, Theme.textTertiary)
                    }
                }
                Spacer(minLength: Space.s)
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(hovering ? Theme.text : Theme.textTertiary)
            }
            .padding(.horizontal, Space.m)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .fill(Color.white.opacity(hovering ? 0.06 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Space.s)
        .padding(.bottom, Space.s)
        .onHover { hovering = $0 }
        .help("Settings")
    }
}
