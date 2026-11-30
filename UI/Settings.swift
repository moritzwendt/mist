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

struct SettingsPage: View {
    @ObservedObject var steamAuth: SteamAuthManager
    @ObservedObject var processManager: ProcessManager
    @ObservedObject var updater: UpdateManager
    @ObservedObject var library: GameLibrary
    let onOpenProfile: () -> Void

    @State private var chime = UserDefaults.standard.object(forKey: "achievementChimeEnabled") == nil
        || UserDefaults.standard.bool(forKey: "achievementChimeEnabled")
    @State private var engineBytes: Int64?
    @State private var pendingReset: ResetKind?
    @State private var connectingSteam = false
    @State private var connectingEpic = false
    @State private var renderer: D3DMetalProvider?
    @State private var installLocation = InstallLocation.custom

    private var installedBytes: Int64 {
        library.games.filter(\.isInstalled).reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 72) {
                Text("Settings").textStyle(.page)
                group("Accounts") {
                    steamAccount
                    epicAccount
                }
                group("General") {
                    LineRow(title: "Sound for new achievements") { BinaryToggle(isOn: $chime) }
                    LineRow(title: "Check for updates on launch") { BinaryToggle(isOn: $updater.autoCheck) }
                }
                group("Graphics") {
                    LineRow(title: "DXVK", value: DXVKManager.isBundled ? "Bundled" : "Not found") {
                        Dot(filled: DXVKManager.isBundled, color: DXVKManager.isBundled ? Theme.bone : Theme.smoke)
                    }
                    LineRow(title: "D3DMetal", value: renderer.map { "Using \($0.name)" } ?? "Not found") {
                        if renderer != nil {
                            Dot()
                        } else {
                            Button("How to add") {
                                if let url = URL(string: "https://github.com/98przem/mist#compatibility") { NSWorkspace.shared.open(url) }
                            }
                            .buttonStyle(.textual)
                        }
                    }
                }
                group("Storage") {
                    LineRow(title: "Install location", value: installLocation.map(InstallSheet.display) ?? "Default") {
                        if installLocation != nil {
                            Button("Use default") {
                                InstallLocation.custom = nil
                                installLocation = nil
                            }
                            .buttonStyle(.textual)
                        }
                        Button("Change…", action: chooseInstallLocation).buttonStyle(.textual)
                    }
                    LineRow(title: "Games", value: Format.bytes(installedBytes))
                    LineRow(title: "Engine", value: engineBytes.map(Format.bytes) ?? "Measuring")
                    LineRow(title: "Wine", value: library.wineDir.path) {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([library.wineDir]) }.buttonStyle(.textual)
                    }
                    LineRow(title: "Prefix", value: library.supportDir.path) {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([library.supportDir]) }.buttonStyle(.textual)
                    }
                    LineRow(title: "DepotDownloader", value: DepotDownloaderManager.isInstalled ? "Ready" : "Installed with the first Steam game")
                    LineRow(title: "Library") {
                        Button("Rescan") { library.scan() }.buttonStyle(.outline)
                    }
                }
                group("Updates") {
                    LineRow(title: "Mist \(updater.currentVersion)", value: updateStatus) { updateAction }
                    if case .available(let version, let notes, _, _) = updater.state, !notes.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("What's new in \(version)").textStyle(.label, Theme.ash)
                            Text(notes).textStyle(.body, Theme.ash).textSelection(.enabled)
                        }
                        .padding(.vertical, 18)
                    }
                }
                group("Reset") {
                    LineRow(title: "Library and logins") {
                        Button("Reset…") { pendingReset = .libraryAndLogins }.buttonStyle(.danger)
                    }
                    LineRow(title: "Everything") {
                        Button("Reset…") { pendingReset = .everything }.buttonStyle(.danger)
                    }
                }
            }
            .frame(maxWidth: 1000, alignment: .leading)
            .padding(.horizontal, Space.page)
            .padding(.top, 96)
            .padding(.bottom, Space.bottomClearance)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.black)
        .task {
            renderer = D3DMetalProvider.detect()
            processManager.checkEpicLogin()
            guard engineBytes == nil else { return }
            let directory = library.wineDir
            engineBytes = await Task.detached(priority: .utility) { DiskUsage.size(of: directory) }.value
        }
        .onChange(of: chime) { _, value in UserDefaults.standard.set(value, forKey: "achievementChimeEnabled") }
        .onChange(of: steamAuth.isLoggedIn) { _, value in if value { connectingSteam = false } }
        .onChange(of: processManager.epicLoggedIn) { _, value in if value { connectingEpic = false } }
        .alert(pendingReset?.title ?? "", isPresented: Binding(get: { pendingReset != nil }, set: { if !$0 { pendingReset = nil } }),
               presenting: pendingReset) { kind in
            Button("Reset and quit", role: .destructive) {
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

    private func chooseInstallLocation() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.directoryURL = installLocation ?? FileManager.default.homeDirectoryForCurrentUser
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            InstallLocation.custom = url
            installLocation = url
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: title)
            content()
        }
    }

    @ViewBuilder private var steamAccount: some View {
        if steamAuth.isLoggedIn {
            AccountLine(name: steamAuth.personaName.isEmpty ? steamAuth.accountName : steamAuth.personaName,
                        service: "Steam", avatarURL: steamAuth.avatarURL, error: library.lastError) {
                Button("Profile", action: onOpenProfile).buttonStyle(.textual)
                Button("Sign out") { steamAuth.logOut() }.buttonStyle(.outline)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                LineRow(title: "Steam", value: "Not connected", height: 72) {
                    Button(connectingSteam ? "Cancel" : "Connect") {
                        connectingSteam.toggle()
                        if !connectingSteam { steamAuth.stopPolling() }
                    }
                    .buttonStyle(MistButtonStyle(look: connectingSteam ? .text : .solid))
                }
                if let error = library.lastError {
                    Text(error).textStyle(.meta, Theme.alert).padding(.vertical, 12)
                }
                if connectingSteam {
                    SteamSignInPanel(auth: steamAuth)
                        .padding(.vertical, 28)
                    Rule()
                }
            }
        }
    }

    @ViewBuilder private var epicAccount: some View {
        if processManager.epicLoggedIn {
            AccountLine(name: processManager.epicUsername, service: "Epic", avatarURL: nil, error: nil) {
                Button("Sign out") { processManager.epicLogOut() }.buttonStyle(.outline)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                LineRow(title: "Epic", value: "Not connected", height: 72) {
                    Button(connectingEpic ? "Cancel" : "Connect") { connectingEpic.toggle() }
                        .buttonStyle(MistButtonStyle(look: connectingEpic ? .text : .solid))
                }
                if connectingEpic {
                    EpicSignInPanel(processManager: processManager)
                        .padding(.vertical, 28)
                    Rule()
                }
            }
        }
    }

    private var updateStatus: String {
        switch updater.state {
        case .idle: return "Not checked yet"
        case .checking: return "Checking"
        case .upToDate: return "Up to date"
        case .available(let version, _, _, _): return "Version \(version) is available"
        case .downloading(let fraction): return "Downloading \(Format.percent(fraction))"
        case .readyToRelaunch: return "Installing"
        case .failed(let message): return message
        }
    }

    @ViewBuilder private var updateAction: some View {
        switch updater.state {
        case .checking, .readyToRelaunch:
            Spinner()
        case .downloading(let fraction):
            ProgressLine(value: fraction, height: 2).frame(width: 140)
        case .available(let version, _, let zipURL, let sha256):
            Button("Install and relaunch") { updater.downloadAndInstall(version: version, zipURL: zipURL, sha256: sha256) }.buttonStyle(.solid)
        default:
            Button("Check now") { Task { await updater.check(userInitiated: true) } }.buttonStyle(.outline)
        }
    }
}

private struct AccountLine<Actions: View>: View {
    let name: String
    let service: String
    let avatarURL: URL?
    let error: String?
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                AccountAvatar(url: avatarURL, name: name, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).textStyle(.heading)
                    Text(service).textStyle(.meta, Theme.ash)
                }
                Spacer(minLength: 16)
                HStack(spacing: 16) { actions() }
            }
            .frame(minHeight: 80)
            if let error {
                Text(error).textStyle(.meta, Theme.alert).padding(.bottom, 14)
            }
            Rule()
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
        VStack(alignment: .leading, spacing: 22) {
            if usePassword { credentials } else { qr }
            if let error = auth.errorText {
                HStack(spacing: 16) {
                    Text(error).textStyle(.meta, Theme.alert).fixedSize(horizontal: false, vertical: true)
                    if !usePassword {
                        Button("Try again") { auth.startQRLogin() }.buttonStyle(.textual)
                    }
                }
            }
            Button(usePassword ? "Use QR code instead" : "Sign in with password instead", action: switchMethod)
                .buttonStyle(.textual)
        }
        .onAppear {
            if !auth.isLoggedIn && !usePassword && auth.qrChallengeURL == nil && !auth.isPolling {
                auth.startQRLogin()
            }
        }
        .onDisappear { auth.stopPolling() }
    }

    private var qr: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(spacing: 10) {
                ZStack {
                    if let payload = auth.qrChallengeURL {
                        Color.white
                        QRCodeImage(payload: payload).padding(12)
                    } else {
                        Theme.ink
                        Spinner()
                    }
                }
                .frame(width: 168, height: 168)
                .clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                QRCountdown(expiresAt: auth.qrExpiresAt).frame(width: 168)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Scan with the Steam app").textStyle(.heading)
                Text(auth.isPolling ? "Waiting for you to confirm on your phone" : auth.qrStatusText)
                    .textStyle(.body, Theme.ash)
            }
        }
    }

    @ViewBuilder private var credentials: some View {
        if let kind = auth.guardCodeType {
            VStack(alignment: .leading, spacing: 12) {
                Text(kind == 3 ? "Enter the code from the Steam app" : "Enter the code Steam sent by email").textStyle(.heading)
                HStack(spacing: 10) {
                    Field(placeholder: "Code", text: $guardCode, onSubmit: submitCode).frame(width: 180)
                    Button("Confirm", action: submitCode)
                        .buttonStyle(.solid)
                        .disabled(guardCode.trimmingCharacters(in: .whitespaces).isEmpty || auth.isSubmittingCredentials)
                    if auth.isSubmittingCredentials { Spinner() }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Field(placeholder: "Steam username", text: $username)
                Field(placeholder: "Password", text: $password, secure: true, onSubmit: submitCredentials)
                HStack(spacing: 10) {
                    Button("Sign in", action: submitCredentials)
                        .buttonStyle(.solid)
                        .disabled(username.isEmpty || password.isEmpty || auth.isSubmittingCredentials)
                    if auth.isSubmittingCredentials { Spinner() }
                }
                .padding(.top, 6)
            }
            .frame(maxWidth: 360)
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
            ProgressLine(value: fraction, height: 2, tint: fraction > 0.25 ? Theme.bone : Theme.warn)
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
        VStack(alignment: .leading, spacing: 14) {
            if processManager.epicLoginInProgress {
                HStack(spacing: 10) {
                    Spinner()
                    Text("Signing in").textStyle(.body, Theme.ash)
                }
            } else if !started {
                Button {
                    started = true
                    processManager.epicOpenLoginPage()
                } label: {
                    Label("Open Epic sign in", systemImage: "arrow.up.right")
                }
                .buttonStyle(.solid)
            } else {
                Text("Sign in on the page that opened, then copy everything it shows and paste it here.")
                    .textStyle(.body, Theme.ash)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Field(placeholder: "Paste here", text: $code, onSubmit: submit)
                    Button("Sign in", action: submit)
                        .buttonStyle(.solid)
                        .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .frame(maxWidth: 620)
                HStack(spacing: 20) {
                    Button("Open page again") { processManager.epicOpenLoginPage() }.buttonStyle(.textual)
                    Button("Start over") {
                        started = false
                        code = ""
                    }
                    .buttonStyle(.textual)
                }
            }
            if !processManager.epicLoginError.isEmpty {
                Text(processManager.epicLoginError)
                    .textStyle(.meta, Theme.alert)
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
