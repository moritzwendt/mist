import SwiftUI
import AppKit

struct SettingsWindow: View {
    let store: MistStore
    @AppStorage("settingsTab") private var tab = SettingsTab.accounts.rawValue

    var body: some View {
        TabView(selection: $tab) {
            AccountsSettings(steamAuth: store.steamAuth, processManager: store.processManager, library: store.library)
                .tabItem { Label("Accounts", systemImage: "person.crop.circle") }
                .tag(SettingsTab.accounts.rawValue)
            GeneralSettings(updater: store.updater)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general.rawValue)
            GraphicsSettings()
                .tabItem { Label("Graphics", systemImage: "cpu") }
                .tag(SettingsTab.graphics.rawValue)
            StorageSettings(library: store.library)
                .tabItem { Label("Storage", systemImage: "internaldrive") }
                .tag(SettingsTab.storage.rawValue)
            UpdatesSettings(updater: store.updater)
                .tabItem { Label("Updates", systemImage: "arrow.down.circle") }
                .tag(SettingsTab.updates.rawValue)
        }
        .frame(width: 640, height: 540)
        .preferredColorScheme(.dark)
        .tint(Theme.signal)
    }
}

private struct SettingsForm<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        Form(content: content)
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Theme.canvas)
    }
}

private struct AccountsSettings: View {
    @ObservedObject var steamAuth: SteamAuthManager
    @ObservedObject var processManager: ProcessManager
    @ObservedObject var library: GameLibrary
    @State private var connectingSteam = false
    @State private var connectingEpic = false

    var body: some View {
        SettingsForm {
            Section {
                if steamAuth.isLoggedIn {
                    LabeledContent {
                        HStack(spacing: Space.s) {
                            Button("Profile") { openProfile() }
                            Button("Sign Out") { steamAuth.logOut() }
                        }
                    } label: {
                        AccountLabel(name: steamAuth.personaName.isEmpty ? steamAuth.accountName : steamAuth.personaName,
                                     detail: steamAuth.accountName, avatarURL: steamAuth.avatarURL)
                    }
                } else {
                    LabeledContent("Not connected") {
                        Button(connectingSteam ? "Cancel" : "Connect…") {
                            connectingSteam.toggle()
                            if !connectingSteam { steamAuth.stopPolling() }
                        }
                    }
                    if connectingSteam {
                        SteamSignInPanel(auth: steamAuth)
                            .padding(.vertical, Space.s)
                    }
                }
                if let error = library.lastError {
                    Text(error).textStyle(.callout, Theme.negative)
                }
            } header: {
                Text("Steam")
            }

            Section {
                if processManager.epicLoggedIn {
                    LabeledContent {
                        Button("Sign Out") { processManager.epicLogOut() }
                    } label: {
                        AccountLabel(name: processManager.epicUsername, detail: "Epic Games", avatarURL: nil)
                    }
                } else {
                    LabeledContent("Not connected") {
                        Button(connectingEpic ? "Cancel" : "Connect…") { connectingEpic.toggle() }
                    }
                    if connectingEpic {
                        EpicSignInPanel(processManager: processManager)
                            .padding(.vertical, Space.s)
                    }
                }
            } header: {
                Text("Epic")
            }
        }
        .onAppear { processManager.checkEpicLogin() }
        .onChange(of: steamAuth.isLoggedIn) { _, value in if value { connectingSteam = false } }
        .onChange(of: processManager.epicLoggedIn) { _, value in if value { connectingEpic = false } }
    }

    private func openProfile() {
        guard !steamAuth.steamID.isEmpty,
              let url = URL(string: "https://steamcommunity.com/profiles/\(steamAuth.steamID)") else { return }
        NSWorkspace.shared.open(url)
    }
}

private struct AccountLabel: View {
    let name: String
    let detail: String
    let avatarURL: URL?

    var body: some View {
        HStack(spacing: Space.m) {
            AccountAvatar(url: avatarURL, name: name, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).textStyle(.headline)
                Text(detail).textStyle(.data, Theme.textTertiary)
            }
        }
    }
}

private struct GeneralSettings: View {
    @ObservedObject var updater: UpdateManager
    @State private var chime = UserDefaults.standard.object(forKey: "achievementChimeEnabled") == nil
        || UserDefaults.standard.bool(forKey: "achievementChimeEnabled")

    var body: some View {
        SettingsForm {
            Section {
                Toggle("Sound for new achievements", isOn: $chime)
                    .onChange(of: chime) { _, value in
                        UserDefaults.standard.set(value, forKey: "achievementChimeEnabled")
                    }
                Toggle("Check for updates on launch", isOn: $updater.autoCheck)
            }
        }
        .toggleStyle(.switch)
    }
}

private struct GraphicsSettings: View {
    @State private var renderer: D3DMetalProvider?

    var body: some View {
        SettingsForm {
            Section {
                LabeledContent("DXVK") {
                    StateValue(text: DXVKManager.isBundled ? "Bundled" : "Not found", on: DXVKManager.isBundled)
                }
                LabeledContent("D3DMetal") {
                    if let renderer {
                        StateValue(text: renderer.name, on: true)
                    } else {
                        Link("How to Add", destination: URL(string: "https://github.com/98przem/mist#compatibility")!)
                    }
                }
            } header: {
                Text("Renderers")
            }
        }
        .onAppear { renderer = D3DMetalProvider.detect() }
    }
}

private struct StateValue: View {
    let text: String
    let on: Bool

    var body: some View {
        HStack(spacing: 6) {
            StatusDot(color: on ? Theme.positive : Theme.textQuaternary, size: 6)
            Text(text).textStyle(.data, Theme.textSecondary)
        }
    }
}

private enum ResetKind: Identifiable {
    case libraryAndLogins, everything

    var id: Self { self }

    var title: String {
        switch self {
        case .libraryAndLogins: return "Reset library and logins?"
        case .everything: return "Reset everything?"
        }
    }

    var message: String {
        switch self {
        case .libraryAndLogins:
            return "Removes every installed game, your Steam and Epic logins, custom apps and per game settings. The Wine engine is kept. Mist quits afterwards. This can't be undone."
        case .everything:
            return "Removes installed games, logins, custom apps, settings and the Wine engine (about 200 MB to download again). Mist quits afterwards. This can't be undone."
        }
    }
}

enum DiskUsage {
    static func size(of directory: URL) -> Int64 {
        guard let walker = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var sum: Int64 = 0
        for case let file as URL in walker {
            sum += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return sum
    }
}

private struct StorageSettings: View {
    @ObservedObject var library: GameLibrary
    @State private var engineBytes: Int64?
    @State private var pendingReset: ResetKind?

    private var installedBytes: Int64 {
        library.games.filter(\.isInstalled).reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        SettingsForm {
            Section {
                LabeledContent("Games") { Text(Format.bytes(installedBytes)).textStyle(.data, Theme.textSecondary) }
                LabeledContent("Engine") {
                    if let engineBytes {
                        Text(Format.bytes(engineBytes)).textStyle(.data, Theme.textSecondary)
                    } else {
                        Spinner()
                    }
                }
                LabeledContent("DepotDownloader") {
                    StateValue(text: DepotDownloaderManager.isInstalled ? "Ready" : "Installed with the first game",
                               on: DepotDownloaderManager.isInstalled)
                }
            } header: {
                Text("Usage")
            }

            Section {
                PathRow(title: "Wine", url: library.wineDir)
                PathRow(title: "Prefix", url: library.supportDir)
                LabeledContent("Library") {
                    Button("Rescan") { library.scan() }
                }
            } header: {
                Text("Locations")
            }

            Section {
                LabeledContent("Library and logins") {
                    Button("Reset…", role: .destructive) { pendingReset = .libraryAndLogins }
                }
                LabeledContent("Everything") {
                    Button("Reset…", role: .destructive) { pendingReset = .everything }
                }
            } header: {
                Text("Reset")
            }
        }
        .task {
            guard engineBytes == nil else { return }
            let directory = library.wineDir
            engineBytes = await Task.detached(priority: .utility) { DiskUsage.size(of: directory) }.value
        }
        .alert(pendingReset?.title ?? "", isPresented: Binding(get: { pendingReset != nil }, set: { if !$0 { pendingReset = nil } }),
               presenting: pendingReset) { kind in
            Button("Reset and Quit", role: .destructive) {
                switch kind {
                case .libraryAndLogins: MistReset.resetLibraryAndLogins()
                case .everything: MistReset.fullReset()
                }
                NSApp.terminate(nil)
            }
            Button("Cancel", role: .cancel) { pendingReset = nil }
        } message: { kind in
            Text(kind.message)
        }
    }
}

private struct PathRow: View {
    let title: String
    let url: URL

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: Space.s) {
                Text(url.path)
                    .textStyle(.data, Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                GlyphButton(symbol: "arrow.up.forward.square", label: "Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
        }
    }
}

private struct UpdatesSettings: View {
    @ObservedObject var updater: UpdateManager

    var body: some View {
        SettingsForm {
            Section {
                LabeledContent {
                    action
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Mist \(updater.currentVersion)").textStyle(.headline)
                        Text(status).textStyle(.data, statusColor)
                    }
                }
            }
            if case .available(let version, let notes, _) = updater.state, !notes.isEmpty {
                Section {
                    Text(notes)
                        .textStyle(.callout, Theme.textSecondary)
                        .textSelection(.enabled)
                } header: {
                    Text("What's new in \(version)")
                }
            }
        }
    }

    private var status: String {
        switch updater.state {
        case .idle: return "Not checked yet"
        case .checking: return "Checking"
        case .upToDate: return "Up to date"
        case .available(let version, _, _): return "Version \(version) available"
        case .downloading(let fraction): return "Downloading \(Format.percent(fraction))"
        case .readyToRelaunch: return "Installing"
        case .failed(let message): return message
        }
    }

    private var statusColor: Color {
        switch updater.state {
        case .available: return Theme.signal
        case .failed: return Theme.negative
        default: return Theme.textTertiary
        }
    }

    @ViewBuilder private var action: some View {
        switch updater.state {
        case .checking, .readyToRelaunch:
            Spinner()
        case .downloading(let fraction):
            ProgressBar(value: fraction, height: 3).frame(width: 120)
        case .available(let version, _, let zipURL):
            Button("Install and Relaunch") { updater.downloadAndInstall(version: version, zipURL: zipURL) }
                .buttonStyle(.borderedProminent)
        default:
            Button("Check Now") { Task { await updater.check(userInitiated: true) } }
        }
    }
}

struct SteamSignInPanel: View {
    @ObservedObject var auth: SteamAuthManager
    @State private var usePassword = false
    @State private var username = ""
    @State private var password = ""
    @State private var guardCode = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if usePassword { credentials } else { qr }
            if let error = auth.errorText {
                HStack(spacing: Space.m) {
                    Text(error)
                        .textStyle(.callout, Theme.negative)
                        .fixedSize(horizontal: false, vertical: true)
                    if !usePassword {
                        Button("Try Again") { auth.startQRLogin() }
                            .buttonStyle(.link)
                    }
                }
            }
            Button(usePassword ? "Use QR code instead" : "Sign in with password instead", action: switchMethod)
                .buttonStyle(.link)
                .font(.system(size: 12))
        }
        .onAppear {
            if !auth.isLoggedIn && !usePassword && auth.qrChallengeURL == nil && !auth.isPolling {
                auth.startQRLogin()
            }
        }
        .onDisappear { auth.stopPolling() }
    }

    private var qr: some View {
        HStack(alignment: .top, spacing: Space.xl) {
            VStack(spacing: Space.s) {
                ZStack {
                    if let payload = auth.qrChallengeURL {
                        Color.white
                        QRCodeImage(payload: payload).padding(10)
                    } else {
                        Theme.raised
                        Spinner()
                    }
                }
                .frame(width: 140, height: 140)
                .clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                QRCountdown(expiresAt: auth.qrExpiresAt)
                    .frame(width: 140)
            }
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Scan with the Steam app").textStyle(.headline)
                Text(auth.isPolling ? "Waiting for confirmation" : auth.qrStatusText)
                    .textStyle(.callout, Theme.textSecondary)
            }
            .padding(.top, Space.xs)
        }
    }

    @ViewBuilder private var credentials: some View {
        if let kind = auth.guardCodeType {
            VStack(alignment: .leading, spacing: Space.s) {
                Text(kind == 3 ? "Enter the code from the Steam app" : "Enter the code Steam sent by email")
                    .textStyle(.callout, Theme.textSecondary)
                HStack(spacing: Space.s) {
                    TextField("Code", text: $guardCode)
                        .textFieldStyle(.roundedBorder)
                        .font(TextStyle.data.font)
                        .frame(width: 160)
                        .onSubmit(submitCode)
                    Button("Confirm", action: submitCode)
                        .buttonStyle(.borderedProminent)
                        .disabled(guardCode.trimmingCharacters(in: .whitespaces).isEmpty || auth.isSubmittingCredentials)
                    if auth.isSubmittingCredentials { Spinner() }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: Space.s) {
                TextField("Steam username", text: $username)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                SecureField("Password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(submitCredentials)
                HStack(spacing: Space.s) {
                    Button("Sign In", action: submitCredentials)
                        .buttonStyle(.borderedProminent)
                        .disabled(username.isEmpty || password.isEmpty || auth.isSubmittingCredentials)
                    if auth.isSubmittingCredentials { Spinner() }
                }
                .padding(.top, Space.xs)
            }
            .frame(maxWidth: 300)
        }
    }

    private func switchMethod() {
        usePassword.toggle()
        auth.errorText = nil
        if usePassword {
            auth.stopPolling()
            auth.qrChallengeURL = nil
            auth.qrExpiresAt = nil
        } else {
            auth.startQRLogin()
        }
    }

    private func submitCredentials() {
        guard !username.isEmpty, !password.isEmpty, !auth.isSubmittingCredentials else { return }
        auth.startCredentialsLogin(username: username, password: password)
    }

    private func submitCode() {
        guard !guardCode.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        auth.submitGuardCode(guardCode)
    }
}

struct QRCountdown: View {
    let expiresAt: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let fraction = remaining(at: context.date)
            ProgressBar(value: fraction, height: 2, tint: fraction > 0.25 ? Theme.textSecondary : Theme.caution)
        }
    }

    private func remaining(at date: Date) -> Double {
        guard let expiresAt else { return 0 }
        return max(0, min(1, expiresAt.timeIntervalSince(date) / Double(SteamAuthManager.qrLifetimeSeconds)))
    }
}

struct EpicSignInPanel: View {
    @ObservedObject var processManager: ProcessManager
    @State private var started = false
    @State private var code = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if processManager.epicLoginInProgress {
                HStack(spacing: Space.s) {
                    Spinner()
                    Text("Signing in").textStyle(.callout, Theme.textSecondary)
                }
            } else if !started {
                Button {
                    started = true
                    processManager.epicOpenLoginPage()
                } label: {
                    Label("Open Epic Sign In", systemImage: "arrow.up.right")
                }
            } else {
                Text("Sign in on the page that opened, then copy everything it shows and paste it here.")
                    .textStyle(.callout, Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: Space.s) {
                    TextField("Paste here", text: $code)
                        .textFieldStyle(.roundedBorder)
                        .font(TextStyle.data.font)
                        .onSubmit(submit)
                    Button("Sign In", action: submit)
                        .buttonStyle(.borderedProminent)
                        .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                HStack(spacing: Space.l) {
                    Button("Open page again") { processManager.epicOpenLoginPage() }
                        .buttonStyle(.link)
                    Button("Start over") {
                        started = false
                        code = ""
                    }
                    .buttonStyle(.link)
                }
                .font(.system(size: 12))
            }
            if !processManager.epicLoginError.isEmpty {
                Text(processManager.epicLoginError)
                    .textStyle(.callout, Theme.negative)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func submit() {
        let value = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        processManager.epicLoginWithCode(value)
        code = ""
    }
}
