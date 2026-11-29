import SwiftUI
import AppKit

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

struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: title)
            Panel(content: content)
        }
    }
}

struct SettingRow<Trailing: View>: View {
    let title: String
    var value: String? = nil
    var monospacedValue = false
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            Text(title)
                .font(Theme.font(12.5))
                .foregroundStyle(Theme.text)
                .frame(minWidth: 110, alignment: .leading)
            if let value {
                Text(value)
                    .font(monospacedValue ? Theme.mono(11.5) : Theme.font(12.5))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 10)
            trailing()
        }
        .frame(minHeight: 46)
    }
}

extension SettingRow where Trailing == EmptyView {
    init(title: String, value: String? = nil, monospacedValue: Bool = false) {
        self.init(title: title, value: value, monospacedValue: monospacedValue) { EmptyView() }
    }
}

struct SettingsPage: View {
    @ObservedObject var steamAuth: SteamAuthManager
    @ObservedObject var processManager: ProcessManager
    @ObservedObject var updater: UpdateManager
    @ObservedObject var library: GameLibrary
    let onRescan: () -> Void
    let onOpenProfile: () -> Void

    @State private var chime = UserDefaults.standard.object(forKey: "achievementChimeEnabled") == nil
        || UserDefaults.standard.bool(forKey: "achievementChimeEnabled")
    @State private var engineBytes: Int64?
    @State private var pendingReset: ResetKind?
    @State private var connectingSteam = false
    @State private var connectingEpic = false
    @State private var renderer: D3DMetalProvider?

    private var installedBytes: Int64 {
        library.games.filter(\.isInstalled).reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Settings")
                .padding(.horizontal, Theme.pagePadding)
                .padding(.top, 20)
                .padding(.bottom, 14)
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    accounts
                    general
                    graphics
                    storage
                    updates
                    reset
                }
                .padding(.horizontal, Theme.pagePadding)
                .padding(.top, 26)
                .padding(.bottom, 48)
                .frame(maxWidth: 700, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task {
            renderer = D3DMetalProvider.detect()
            processManager.checkEpicLogin()
            await measureEngine()
        }
        .onChange(of: steamAuth.isLoggedIn) { _, signedIn in if signedIn { connectingSteam = false } }
        .onChange(of: processManager.epicLoggedIn) { _, signedIn in if signedIn { connectingEpic = false } }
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

    private var accounts: some View {
        SettingsSection(title: "Accounts") {
            steamAccount
            Hairline()
            epicAccount
        }
    }

    @ViewBuilder private var steamAccount: some View {
        if steamAuth.isLoggedIn {
            HStack(spacing: 12) {
                AccountAvatar(url: steamAuth.avatarURL, name: steamAuth.accountName, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(steamAuth.personaName.isEmpty ? steamAuth.accountName : steamAuth.personaName)
                        .font(Theme.font(12.5, .medium))
                        .foregroundStyle(Theme.text)
                    Text("Steam")
                        .font(Theme.font(11.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: 10)
                Button("Profile", action: onOpenProfile)
                    .buttonStyle(.action(.quiet, compact: true))
                Button("Sign Out") { steamAuth.logOut() }
                    .buttonStyle(.action(.secondary, compact: true))
            }
            .frame(minHeight: 56)
            if let error = library.lastError {
                Text(error)
                    .font(Theme.font(11.5))
                    .foregroundStyle(Theme.negative)
                    .padding(.bottom, 12)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                SettingRow(title: "Steam", value: "Not connected") {
                    Button(connectingSteam ? "Cancel" : "Connect") {
                        connectingSteam.toggle()
                        if !connectingSteam { steamAuth.stopPolling() }
                    }
                    .buttonStyle(.action(connectingSteam ? .quiet : .secondary, compact: true))
                }
                if let error = library.lastError {
                    Text(error)
                        .font(Theme.font(11.5))
                        .foregroundStyle(Theme.negative)
                        .padding(.bottom, 12)
                }
                if connectingSteam {
                    SteamSignInPanel(auth: steamAuth)
                        .padding(.bottom, 16)
                        .padding(.top, 2)
                }
            }
        }
    }

    @ViewBuilder private var epicAccount: some View {
        if processManager.epicLoggedIn {
            HStack(spacing: 12) {
                AccountAvatar(url: nil, name: processManager.epicUsername, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(processManager.epicUsername)
                        .font(Theme.font(12.5, .medium))
                        .foregroundStyle(Theme.text)
                    Text("Epic")
                        .font(Theme.font(11.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer(minLength: 10)
                Button("Sign Out") { processManager.epicLogOut() }
                    .buttonStyle(.action(.secondary, compact: true))
            }
            .frame(minHeight: 56)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                SettingRow(title: "Epic", value: "Not connected") {
                    Button(connectingEpic ? "Cancel" : "Connect") { connectingEpic.toggle() }
                        .buttonStyle(.action(connectingEpic ? .quiet : .secondary, compact: true))
                }
                if connectingEpic {
                    EpicSignInPanel(processManager: processManager)
                        .padding(.bottom, 16)
                        .padding(.top, 2)
                }
            }
        }
    }

    private var general: some View {
        SettingsSection(title: "General") {
            Toggle(isOn: $chime) {
                Text("Sound for new achievements")
                    .font(Theme.font(12.5))
                    .foregroundStyle(Theme.text)
            }
            .toggleStyle(SwitchStyle())
            .frame(minHeight: 46)
            .onChange(of: chime) { _, value in
                UserDefaults.standard.set(value, forKey: "achievementChimeEnabled")
            }
            Hairline()
            Toggle(isOn: $updater.autoCheck) {
                Text("Check for updates on launch")
                    .font(Theme.font(12.5))
                    .foregroundStyle(Theme.text)
            }
            .toggleStyle(SwitchStyle())
            .frame(minHeight: 46)
        }
    }

    private var graphics: some View {
        SettingsSection(title: "Graphics") {
            SettingRow(title: "DXVK", value: DXVKManager.isBundled ? "Bundled" : "Not found") {
                StatusDot(color: DXVKManager.isBundled ? Theme.positive : Theme.textTertiary)
            }
            Hairline()
            SettingRow(title: "D3DMetal", value: renderer.map { "Using \($0.name)" } ?? "Not found") {
                if renderer != nil {
                    StatusDot(color: Theme.positive)
                } else {
                    TextLink(title: "How to add") {
                        if let url = URL(string: "https://github.com/98przem/mist#compatibility") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
    }

    private var storage: some View {
        SettingsSection(title: "Storage") {
            SettingRow(title: "Games", value: Format.bytes(installedBytes))
            Hairline()
            SettingRow(title: "Engine", value: engineBytes.map(Format.bytes) ?? "Measuring")
            Hairline()
            SettingRow(title: "Wine", value: library.wineDir.path, monospacedValue: true) {
                IconButton(symbol: "folder", label: "Show in Finder", size: 26) {
                    NSWorkspace.shared.activateFileViewerSelecting([library.wineDir])
                }
            }
            Hairline()
            SettingRow(title: "Prefix", value: library.supportDir.path, monospacedValue: true) {
                IconButton(symbol: "folder", label: "Show in Finder", size: 26) {
                    NSWorkspace.shared.activateFileViewerSelecting([library.supportDir])
                }
            }
            Hairline()
            SettingRow(title: "DepotDownloader", value: DepotDownloaderManager.isInstalled ? "Ready" : "Installed with the first Steam game") {
                StatusDot(color: DepotDownloaderManager.isInstalled ? Theme.positive : Theme.textTertiary)
            }
            Hairline()
            SettingRow(title: "Library") {
                Button("Rescan", action: onRescan)
                    .buttonStyle(.action(.secondary, compact: true))
            }
        }
    }

    private var updates: some View {
        SettingsSection(title: "Updates") {
            SettingRow(title: "Mist \(updater.currentVersion)", value: updateStatus) {
                updateAction
            }
            if case .available(let version, let notes, _) = updater.state, !notes.isEmpty {
                Hairline()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Version \(version)")
                        .font(Theme.font(11.5, .medium))
                        .foregroundStyle(Theme.textSecondary)
                    ScrollView {
                        Text(notes)
                            .font(Theme.font(11.5))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 140)
                }
                .padding(.vertical, 12)
            }
        }
    }

    private var updateStatus: String {
        switch updater.state {
        case .idle: return "Not checked yet"
        case .checking: return "Checking"
        case .upToDate: return "Up to date"
        case .available(let version, _, _): return "Version \(version) available"
        case .downloading(let fraction): return "Downloading \(Int(fraction * 100))%"
        case .readyToRelaunch: return "Installing"
        case .failed(let message): return message
        }
    }

    @ViewBuilder private var updateAction: some View {
        switch updater.state {
        case .checking, .readyToRelaunch:
            Spinner()
        case .downloading(let fraction):
            ProgressLine(value: fraction, height: 2).frame(width: 100)
        case .available(let version, _, let zipURL):
            Button("Install and Relaunch") { updater.downloadAndInstall(version: version, zipURL: zipURL) }
                .buttonStyle(.action(.primary, compact: true))
        default:
            Button("Check Now") { Task { await updater.check(userInitiated: true) } }
                .buttonStyle(.action(.secondary, compact: true))
        }
    }

    private var reset: some View {
        SettingsSection(title: "Reset") {
            SettingRow(title: "Library and logins") {
                Button("Reset…") { pendingReset = .libraryAndLogins }
                    .buttonStyle(.action(.danger, compact: true))
            }
            Hairline()
            SettingRow(title: "Everything") {
                Button("Reset…") { pendingReset = .everything }
                    .buttonStyle(.action(.danger, compact: true))
            }
        }
    }

    private func measureEngine() async {
        guard engineBytes == nil else { return }
        let directory = library.wineDir
        let total: Int64 = await Task.detached(priority: .utility) {
            DiskUsage.size(of: directory)
        }.value
        engineBytes = total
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

struct SteamSignInPanel: View {
    @ObservedObject var auth: SteamAuthManager
    @State private var usePassword = false
    @State private var username = ""
    @State private var password = ""
    @State private var guardCode = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if usePassword {
                credentials
            } else {
                qr
            }
            if let error = auth.errorText {
                HStack(spacing: 12) {
                    Text(error)
                        .font(Theme.font(11.5))
                        .foregroundStyle(Theme.negative)
                        .fixedSize(horizontal: false, vertical: true)
                    if !usePassword {
                        TextLink(title: "Try again") { auth.startQRLogin() }
                    }
                }
            }
            TextLink(title: usePassword ? "Use QR code instead" : "Sign in with password instead", action: switchMethod)
        }
        .onAppear {
            if !auth.isLoggedIn && !usePassword && auth.qrChallengeURL == nil && !auth.isPolling {
                auth.startQRLogin()
            }
        }
        .onDisappear { auth.stopPolling() }
    }

    private var qr: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 6) {
                ZStack {
                    if let payload = auth.qrChallengeURL {
                        Color.white
                        QRCodeImage(payload: payload).padding(9)
                    } else {
                        Theme.raised
                        Spinner()
                    }
                }
                .frame(width: 132, height: 132)
                .clipShape(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous))
                QRCountdown(expiresAt: auth.qrExpiresAt)
                    .frame(width: 132)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Scan with the Steam app")
                    .font(Theme.font(12.5, .medium))
                    .foregroundStyle(Theme.text)
                Text(auth.isPolling ? "Waiting for confirmation" : auth.qrStatusText)
                    .font(Theme.font(11.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder private var credentials: some View {
        if let kind = auth.guardCodeType {
            VStack(alignment: .leading, spacing: 9) {
                Text(kind == 3 ? "Enter the code from the Steam app" : "Enter the code Steam sent by email")
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.textSecondary)
                HStack(spacing: 8) {
                    InputField(placeholder: "Code", text: $guardCode, monospaced: true, onSubmit: submitCode)
                        .frame(width: 160)
                    Button("Confirm", action: submitCode)
                        .buttonStyle(.action(.primary))
                        .disabled(guardCode.trimmingCharacters(in: .whitespaces).isEmpty || auth.isSubmittingCredentials)
                    if auth.isSubmittingCredentials { Spinner() }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                InputField(placeholder: "Steam username", text: $username)
                InputField(placeholder: "Password", text: $password, secure: true, onSubmit: submitCredentials)
                HStack(spacing: 10) {
                    Button("Sign In", action: submitCredentials)
                        .buttonStyle(.action(.primary))
                        .disabled(username.isEmpty || password.isEmpty || auth.isSubmittingCredentials)
                    if auth.isSubmittingCredentials { Spinner() }
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: 280)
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
            ProgressLine(value: fraction, height: 2, tint: fraction > 0.25 ? Theme.textSecondary : Theme.caution)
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
        VStack(alignment: .leading, spacing: 10) {
            if processManager.epicLoginInProgress {
                HStack(spacing: 8) {
                    Spinner()
                    Text("Signing in").font(Theme.font(12)).foregroundStyle(Theme.textSecondary)
                }
            } else if !started {
                Button {
                    started = true
                    processManager.epicOpenLoginPage()
                } label: {
                    Label("Open Epic Sign In", systemImage: "arrow.up.right")
                }
                .buttonStyle(.action(.secondary))
            } else {
                Text("Sign in on the page that opened, then copy everything it shows and paste it here.")
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    InputField(placeholder: "Paste here", text: $code, monospaced: true, onSubmit: submit)
                    Button("Sign In", action: submit)
                        .buttonStyle(.action(.primary))
                        .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .frame(maxWidth: 460)
                HStack(spacing: 16) {
                    TextLink(title: "Open page again") { processManager.epicOpenLoginPage() }
                    TextLink(title: "Start over") {
                        started = false
                        code = ""
                    }
                }
            }
            if !processManager.epicLoginError.isEmpty {
                Text(processManager.epicLoginError)
                    .font(Theme.font(11.5))
                    .foregroundStyle(Theme.negative)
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
