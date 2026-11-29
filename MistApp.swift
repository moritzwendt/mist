import SwiftUI
import Cocoa
import Foundation
import CryptoKit
import CoreImage.CIFilterBuiltins
import GameController
import UniformTypeIdentifiers
import WebKit
import Security

// MARK: - Data Models

enum GameSource: String, Codable {
    case steam = "Steam"
    case epic = "Epic"
    case custom = "My Apps"   // a .exe the user pointed Mist at directly — not from a store
}

enum AntiCheatStatus: String {
    case none = "None"
    case eacEOS = "EAC (EOS)"
    case eacLegacy = "EAC (Legacy)"
    case battleye = "BattlEye"
    case unknown = "Unknown"
}

struct Game: Identifiable, Hashable {
    let id: String          // appid for Steam, app_name for Epic
    let name: String
    let source: GameSource
    let installDir: String
    let sizeBytes: Int64
    let isInstalled: Bool
    var antiCheat: AntiCheatStatus = .none
    var hasLinuxEAC: Bool = false
    var imageURL: String = ""  // cover art URL
    var isFamilyShared: Bool = false  // available via Steam Family library sharing, not owned outright
    var playtimeMinutes: Int = 0     // total, from IPlayerService (0 if unknown)
    var lastPlayed: Date? = nil      // last time this account launched it
    var addedAt: Date? = nil         // when it first appeared in Mist's library (for the "New" ribbon)
    var customExePath: String? = nil // source == .custom: the exact .exe to launch (installDir is just its parent folder)

    var sizeFormatted: String {
        if sizeBytes > 1_073_741_824 {
            return String(format: "%.1f GB", Double(sizeBytes) / 1_073_741_824)
        } else if sizeBytes > 1_048_576 {
            return "\(sizeBytes / 1_048_576) MB"
        } else if sizeBytes > 0 {
            return "\(sizeBytes / 1024) KB"
        }
        return "—"
    }

    // "6h 40m" / "42m" / nil when never played.
    var playtimeFormatted: String? {
        guard playtimeMinutes > 0 else { return nil }
        let h = playtimeMinutes / 60, m = playtimeMinutes % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    // "Yesterday" / "3 days ago" / "Jul 8" — a quiet recency line.
    var lastPlayedFormatted: String? {
        guard let lastPlayed else { return nil }
        let days = Calendar.current.dateComponents([.day], from: lastPlayed, to: Date()).day ?? 0
        switch days {
        case 0: return "Today"
        case 1: return "Yesterday"
        case 2...6: return "\(days) days ago"
        default:
            let f = DateFormatter(); f.dateFormat = "MMM d"
            return f.string(from: lastPlayed)
        }
    }

    // Freshly added to the library within the last day → gets a "New" ribbon.
    var isNew: Bool {
        guard let addedAt else { return false }
        return Date().timeIntervalSince(addedAt) < 24 * 3600
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(source)
    }

    static func == (lhs: Game, rhs: Game) -> Bool {
        lhs.id == rhs.id && lhs.source == rhs.source
    }
}

// Decides how to actually run a game so the UI can offer one obvious "Play" button
// instead of a menu of cryptic runtime choices. Shared by the library card and the
// game detail view so they never disagree.
enum GameActions {
    struct Bundle {
        let onLaunch: () -> Void      // Epic's own launcher (legendary)
        let onLaunchNoEAC: () -> Void // direct exe, basic renderer
        let onLaunchGPTK: () -> Void  // D3DMetal (GPTK/CrossOver), also nulls anti-cheat
    }

    struct Alternate {
        let title: String
        let icon: String
        let run: (Bundle) -> Void
    }

    // The single best way to launch `game` right now.
    static func bestPlay(for game: Game, d3dMetalAvailable: Bool) -> (Bundle) -> Void {
        if game.source == .steam {
            // D3DMetal handles D3D11/12 far better than the built-in renderer; use it
            // when present, otherwise the direct launch.
            return d3dMetalAvailable ? { $0.onLaunchGPTK() } : { $0.onLaunchNoEAC() }
        }
        // Epic: an anti-cheat title can only run offline (Mist doesn't defeat anti-
        // cheat); D3DMetal's path already runs offline, so prefer it there.
        if game.antiCheat != .none { return d3dMetalAvailable ? { $0.onLaunchGPTK() } : { $0.onLaunchNoEAC() } }
        return { $0.onLaunch() }
    }

    // Everything the primary button DIDN'T pick, for the ••• menu.
    static func alternates(for game: Game, d3dMetalAvailable: Bool) -> [Alternate] {
        var out: [Alternate] = []
        if game.source == .steam {
            if d3dMetalAvailable {
                out.append(.init(title: "Play with basic renderer", icon: "square.stack.3d.up") { $0.onLaunchNoEAC() })
            }
        } else {
            if game.antiCheat == .none {
                out.append(.init(title: "Play offline (no anti-cheat)", icon: "shield.slash") {
                    d3dMetalAvailable ? $0.onLaunchGPTK() : $0.onLaunchNoEAC()
                })
            } else {
                out.append(.init(title: "Launch through Epic", icon: "arrowshape.turn.up.right") { $0.onLaunch() })
            }
        }
        return out
    }
}

// MARK: - Mist Environment (native Wine paths + env — no shell scripts)

enum MistEnv {
    static let supportDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Mist")

    // Helper tools (AchievementRelay, patched DepotDownloader, gbe_fork DLLs) ship
    // inside the app bundle at Contents/Resources/tools (see `make tools`). Fall
    // back to the support dir for dev runs of the bare binary, or installs that
    // fetched a tool there. Wine itself is NOT bundled (too big) — still downloaded.
    static var toolsDir: URL {
        if let res = Bundle.main.resourceURL {
            let bundled = res.appendingPathComponent("tools")
            if FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        }
        return supportDir.appendingPathComponent("tools")
    }

    static let wineDir = supportDir.appendingPathComponent("wine")
    static let winePrefix = supportDir
    static var wineBinary: URL { wineDir.appendingPathComponent("bin/wine") }
    static var wineserverBinary: URL { wineDir.appendingPathComponent("bin/wineserver") }

    // Wine binary AND lib/ AND share/ — an interrupted install is incomplete, not "installed"
    static var wineInstalled: Bool {
        let fm = FileManager.default
        return fm.isExecutableFile(atPath: wineBinary.path)
            && fm.fileExists(atPath: wineDir.appendingPathComponent("lib").path)
            && fm.fileExists(atPath: wineDir.appendingPathComponent("share").path)
    }

    // The Sikarugir CX engine ships no support dylibs (it expects the host app to
    // provide them) — they're merged in as a separate setup step. libinotify is the
    // marker: without it wineserver can't even start.
    static var runtimeLibsInstalled: Bool {
        FileManager.default.fileExists(
            atPath: wineDir.appendingPathComponent("lib/libinotify.0.dylib").path)
    }

    static func baseEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["WINEPREFIX"] = winePrefix.path
        env["WINEARCH"] = "win64"
        env["WINEDATADIR"] = wineDir.appendingPathComponent("share/wine").path
        env["DYLD_LIBRARY_PATH"] = wineDir.appendingPathComponent("lib").path
        env["PATH"] = "\(wineDir.appendingPathComponent("bin").path):/usr/bin:/bin:/usr/sbin:/sbin"
        env["WINESERVER"] = wineserverBinary.path
        env["WINEMSYNC"] = "1"
        env["WINEESYNC"] = "1"
        if env["WINEDEBUG"] == nil { env["WINEDEBUG"] = "-all" }
        return env
    }

    @discardableResult
    static func run(_ tool: URL, _ args: [String], env: [String: String]? = nil,
                    cwd: URL? = nil) -> Int32 {
        let p = Process()
        p.executableURL = tool
        p.arguments = args
        if let env = env { p.environment = env }
        if let cwd = cwd { p.currentDirectoryURL = cwd }
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    static func killWineserver() {
        run(wineserverBinary, ["-k"], env: baseEnvironment())
    }

    static func waitWineserver() {
        run(wineserverBinary, ["-w"], env: baseEnvironment())
    }
}

// The in-app equivalent of the dev-only `make reset-steam`/`make reset-all`
// targets — a real user installed via Homebrew has no other way to fully
// start over. Two tiers, matching the Makefile split: the lighter one wipes
// installed games/logins/settings but keeps the downloaded Wine engine (no
// ~200MB re-download); the full one wipes everything, back to true
// first-launch state. Both quit the app afterward — it can't keep running
// with its own prefix/session pulled out from under it.
enum MistReset {
    static func resetLibraryAndLogins() {
        MistEnv.killWineserver()
        MistEnv.waitWineserver()
        let fm = FileManager.default
        let dir = MistEnv.supportDir
        try? fm.removeItem(at: dir.appendingPathComponent("drive_c"))
        for name in ["system.reg", "user.reg", "userdef.reg", ".update-timestamp",
                     "mist_manifest.json", "steam_session.json", "game_settings.json", "custom_apps.json",
                     "downloads.json"] {
            try? fm.removeItem(at: dir.appendingPathComponent(name))
        }
        try? fm.removeItem(at: dir.appendingPathComponent("tools"))
        clearDefaults()
    }

    static func fullReset() {
        MistEnv.killWineserver()
        MistEnv.waitWineserver()
        try? FileManager.default.removeItem(at: MistEnv.supportDir)
        clearDefaults()
    }

    private static func clearDefaults() {
        if let bundleID = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
        }
    }
}

struct SetupError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - Setup Manager (downloads Wine engine + Steam — all native)

final class SetupManager: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let engineName = "WS12WineCX24.0.7_7"
    static let engineURL = URL(string:
        "https://github.com/Sikarugir-App/Engines/releases/download/v1.0/WS12WineCX24.0.7_7.tar.xz")!
    static let engineSHA256 = "203f9e9fd6c2cc77e6525d798a434ced326145db34a356355e05659d3445fd1c"
    // Donor for support dylibs (freetype, gnutls, libinotify…) the CX engine doesn't
    // bundle. Only lib/*.dylib is taken from this archive — the Wine binaries in use
    // remain CrossOver's.
    static let runtimeLibsURL = URL(string:
        "https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.7/wine-staging-11.7-osx64.tar.xz")!
    static let runtimeLibsSHA256 = "fd0b9e54c7c17d972d922b686301c37fe4f3e9986f01f49fdff858118c045d94"

    @Published var wineInstalled = MistEnv.wineInstalled && MistEnv.runtimeLibsInstalled
    @Published var isWorking = false
    @Published var statusText = ""
    @Published var downloadProgress: Double? = nil  // nil = indeterminate
    @Published var errorText: String?

    var isComplete: Bool { wineInstalled }

    func refresh() {
        wineInstalled = MistEnv.wineInstalled && MistEnv.runtimeLibsInstalled
    }

    func runFullSetup() {
        guard !isWorking else { return }
        isWorking = true
        errorText = nil
        Task.detached { [weak self] in
            guard let self else { return }
            do {
                #if arch(arm64)
                if MistEnv.run(URL(fileURLWithPath: "/usr/bin/pgrep"), ["-q", "oahd"]) != 0 {
                    throw SetupError(message: "Rosetta 2 is required to run Wine on Apple Silicon.\nInstall it in Terminal:  softwareupdate --install-rosetta --agree-to-license")
                }
                #endif
                try FileManager.default.createDirectory(
                    at: MistEnv.supportDir, withIntermediateDirectories: true)
                if !MistEnv.wineInstalled { try await self.installWineEngine() }
                if !MistEnv.runtimeLibsInstalled { try await self.installRuntimeLibs() }
                try await self.initPrefixIfNeeded()
                await MainActor.run {
                    self.refresh()
                    self.isWorking = false
                    self.statusText = "Ready!"
                }
            } catch {
                await MainActor.run {
                    self.refresh()
                    self.isWorking = false
                    self.errorText = error.localizedDescription
                }
            }
        }
    }

    // ── Steps ─────────────────────────────────────────────────────────

    private func installWineEngine() async throws {
        let tarball = try await download(Self.engineURL,
                                         status: "Downloading Wine engine (CrossOver 24)…")
        defer { try? FileManager.default.removeItem(at: tarball) }

        await setStatus("Verifying checksum…", progress: nil)
        let hash = try sha256(of: tarball)
        guard hash == Self.engineSHA256 else {
            throw SetupError(message: "The Wine download failed checksum verification. Try again.")
        }

        await setStatus("Extracting Wine…", progress: nil)
        let fm = FileManager.default
        let extractDir = fm.temporaryDirectory.appendingPathComponent("mist-engine-\(UUID().uuidString)")
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: extractDir) }
        guard MistEnv.run(URL(fileURLWithPath: "/usr/bin/tar"),
                          ["xf", tarball.path, "-C", extractDir.path]) == 0 else {
            throw SetupError(message: "Failed to extract the Wine engine archive.")
        }
        // Sikarugir engines extract to wswine.bundle/ at the archive root
        let bundle = extractDir.appendingPathComponent("wswine.bundle")
        guard fm.isExecutableFile(atPath: bundle.appendingPathComponent("bin/wine").path) else {
            throw SetupError(message: "Unexpected engine archive layout (wswine.bundle missing).")
        }

        await setStatus("Installing Wine…", progress: nil)
        // Stage on the same filesystem, then one atomic rename — an interrupted copy
        // never leaves a half-installed (and falsely "complete") Wine tree.
        let staging = MistEnv.supportDir.appendingPathComponent("wine.staging-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        for sub in ["bin", "lib", "share"] {
            try fm.copyItem(at: bundle.appendingPathComponent(sub),
                            to: staging.appendingPathComponent(sub))
        }
        if fm.fileExists(atPath: MistEnv.wineDir.path) { try fm.removeItem(at: MistEnv.wineDir) }
        try fm.moveItem(at: staging, to: MistEnv.wineDir)
    }

    private func installRuntimeLibs() async throws {
        let tarball = try await download(Self.runtimeLibsURL,
                                         status: "Downloading runtime libraries…")
        defer { try? FileManager.default.removeItem(at: tarball) }

        await setStatus("Verifying checksum…", progress: nil)
        let hash = try sha256(of: tarball)
        guard hash == Self.runtimeLibsSHA256 else {
            throw SetupError(message: "The runtime libraries download failed checksum verification. Try again.")
        }

        await setStatus("Installing runtime libraries…", progress: nil)
        let fm = FileManager.default
        let extractDir = fm.temporaryDirectory.appendingPathComponent("mist-libs-\(UUID().uuidString)")
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: extractDir) }
        guard MistEnv.run(URL(fileURLWithPath: "/usr/bin/tar"),
                          ["xf", tarball.path, "-C", extractDir.path]) == 0 else {
            throw SetupError(message: "Failed to extract the runtime libraries archive.")
        }
        guard let app = try fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)
            .first(where: { $0.lastPathComponent.hasSuffix(".app") }) else {
            throw SetupError(message: "Unexpected runtime libraries archive layout.")
        }
        let donorLib = app.appendingPathComponent("Contents/Resources/wine/lib")
        let targetLib = MistEnv.wineDir.appendingPathComponent("lib")
        // Copy every top-level dylib (and its version symlinks) into the engine's lib/.
        // These are generic support libraries — the Wine binaries stay CrossOver's.
        for item in try fm.contentsOfDirectory(at: donorLib, includingPropertiesForKeys: nil) {
            guard item.lastPathComponent.hasSuffix(".dylib") else { continue }
            let dst = targetLib.appendingPathComponent(item.lastPathComponent)
            if fm.fileExists(atPath: dst.path) { continue }
            try fm.copyItem(at: item, to: dst)
        }
        guard MistEnv.runtimeLibsInstalled else {
            throw SetupError(message: "Runtime libraries did not install correctly.")
        }
    }

    private func initPrefixIfNeeded() async throws {
        // Check drive_c/windows, not just drive_c — a failed wineboot can leave an
        // empty drive_c behind, which must not count as an initialized prefix.
        let windowsDir = MistEnv.winePrefix.appendingPathComponent("drive_c/windows")
        guard !FileManager.default.fileExists(atPath: windowsDir.path) else { return }
        await setStatus("Creating Wine prefix (first run takes a minute)…", progress: nil)
        MistEnv.run(MistEnv.wineBinary, ["wineboot", "--init"], env: MistEnv.baseEnvironment())
        MistEnv.waitWineserver()
        guard FileManager.default.fileExists(atPath: windowsDir.path) else {
            throw SetupError(message: "Failed to initialize the Wine prefix.")
        }
    }

    // ── Helpers ───────────────────────────────────────────────────────

    private func setStatus(_ text: String, progress: Double?) async {
        await MainActor.run {
            self.statusText = text
            self.downloadProgress = progress
        }
    }

    private func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = handle.readData(ofLength: 8 * 1024 * 1024)
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // ── Download with progress (URLSession delegate) ──────────────────

    private var downloadContinuation: CheckedContinuation<URL, Error>?
    private lazy var session = URLSession(configuration: .default,
                                          delegate: self, delegateQueue: nil)

    private func download(_ url: URL, status: String) async throws -> URL {
        await setStatus(status, progress: 0)
        return try await withCheckedThrowingContinuation { cont in
            self.downloadContinuation = cont
            self.session.downloadTask(with: url).resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let frac = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        DispatchQueue.main.async { self.downloadProgress = frac }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode >= 400 {
            downloadContinuation?.resume(throwing:
                SetupError(message: "Download failed (HTTP \(http.statusCode))."))
            downloadContinuation = nil
            return
        }
        let name = downloadTask.originalRequest?.url?.lastPathComponent ?? "download"
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString)-\(name)")
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            downloadContinuation?.resume(returning: dest)
        } catch {
            downloadContinuation?.resume(throwing: error)
        }
        downloadContinuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didCompleteWithError error: Error?) {
        if let error = error {
            downloadContinuation?.resume(throwing: error)
            downloadContinuation = nil
        }
    }
}

// MARK: - Game Scanner

// Find the full path to legendary, since .app bundles have a minimal PATH
class LegendaryLocator {
    static let shared = LegendaryLocator()
    lazy var path: String = {
        // Bundled first (see tools/build-tools.sh) — matches AchievementRelay/
        // DepotDownloader, so Epic sign-in works with zero manual setup instead
        // of depending on the user having installed legendary themselves via
        // Homebrew/pip. Falls back to searching the system the same way as
        // before, in case a bundled build somehow doesn't have it.
        let bundled = MistEnv.toolsDir.appendingPathComponent("legendary").path
        if FileManager.default.isExecutableFile(atPath: bundled) { return bundled }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "/Library/Frameworks/Python.framework/Versions/3.9/bin/legendary",
            "/Library/Frameworks/Python.framework/Versions/3.11/bin/legendary",
            "/Library/Frameworks/Python.framework/Versions/3.12/bin/legendary",
            "/Library/Frameworks/Python.framework/Versions/3.13/bin/legendary",
            "/usr/local/bin/legendary",
            "/opt/homebrew/bin/legendary",
            "\(home)/.local/bin/legendary",
            "\(home)/Library/Python/3.9/bin/legendary",
            "\(home)/Library/Python/3.11/bin/legendary",
            "\(home)/Library/Python/3.12/bin/legendary",
        ]
        for p in candidates {
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        // Last resort: try shell
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-l", "-c", "which legendary"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
        proc.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !out.isEmpty && FileManager.default.isExecutableFile(atPath: out) { return out }
        return "/usr/local/bin/legendary"
    }()
}

var legendaryPath: String { LegendaryLocator.shared.path }

class GameLibrary: ObservableObject {
    @Published var games: [Game] = []
    @Published var isScanning = false
    @Published var lastError: String?

    // scan() (local file/legendary scan) and applyOwnedSteamGames() (network fetch)
    // run independently and can finish in either order. Both write through
    // recomputeGames() instead of assigning `games` directly, so whichever finishes
    // last doesn't clobber the other's contribution.
    private var scannedGames: [Game] = []
    private var ownedSteamGames: [OwnedGame] = []
    private var familySharedGames: [FamilySharedGame] = []

    let supportDir = MistEnv.supportDir
    let wineDir = MistEnv.wineDir
    let steamAppsDir = MistEnv.supportDir
        .appendingPathComponent("drive_c/Program Files (x86)/Steam/steamapps")
    let epicDir = MistEnv.supportDir.appendingPathComponent("drive_c/Epic Games")

    var wineExists: Bool { MistEnv.wineInstalled }

    func scan(then completion: (() -> Void)? = nil) {
        isScanning = true

        DispatchQueue.global(qos: .userInitiated).async { [self] in
            var found: [Game] = []

            // Scan Steam games (fast, local file reads)
            found.append(contentsOf: scanSteamGames())

            // Scan Epic games (may call legendary, slower)
            found.append(contentsOf: scanEpicGames())

            // Detect anti-cheat for all games
            for i in found.indices {
                detectAntiCheat(game: &found[i])
            }

            // Custom apps: local JSON, no network/anti-cheat detection needed.
            found.append(contentsOf: CustomAppsManifest.asGames(supportDir: supportDir))

            DispatchQueue.main.async {
                self.scannedGames = found
                self.recomputeGames()
                self.isScanning = false
                completion?()
            }
        }
    }

    // MARK: - Custom apps (Phase 2: install/point-at any .exe)

    func addCustomApp(name: String, exePath: String) {
        CustomAppsManifest.add(name: name, exePath: exePath, supportDir: supportDir)
        scan()
    }

    func removeCustomApp(id: String) {
        CustomAppsManifest.remove(id: id, supportDir: supportDir)
        scan()
    }

    func relocateCustomApp(id: String, newExePath: String) {
        CustomAppsManifest.relocate(id: id, newExePath: newExePath, supportDir: supportDir)
        scan()
    }

    private func recomputeGames() {
        // Playtime / last-played come from the owned-games fetch (IPlayerService),
        // keyed by appid — overlay them onto every matching game, installed or not.
        let statsByID: [String: (playtime: Int, last: Int)] = Dictionary(
            ownedSteamGames.map { ($0.id, ($0.playtimeForever, $0.lastPlayed)) },
            uniquingKeysWith: { a, _ in a })
        func withStats(_ g: Game) -> Game {
            guard g.source == .steam, let s = statsByID[g.id] else { return g }
            var g = g
            g.playtimeMinutes = s.playtime
            g.lastPlayed = s.last > 0 ? Date(timeIntervalSince1970: TimeInterval(s.last)) : nil
            return g
        }

        let existingIDs = Set(scannedGames.filter { $0.source == .steam }.map(\.id))
        let placeholders = ownedSteamGames.filter { !existingIDs.contains($0.id) }.map { og in
            Game(id: og.id, name: og.name, source: .steam, installDir: "",
                sizeBytes: 0, isInstalled: false, imageURL: og.coverURL)
        }
        let ownedOrScannedIDs = existingIDs.union(ownedSteamGames.map(\.id))
        // Games available via Steam Family library sharing that this account doesn't
        // already own/have installed outright. Same install path as any other Steam
        // game (handleInstall/DepotDownloader) — Steam authorizes the download based
        // on the account's real (if temporary) family-shared license, no special-
        // casing needed there.
        var seenFamilyIDs = Set<String>()
        var seenFamilyNames = Set<String>()
        let familyPlaceholders = familySharedGames
            .filter {
                !ownedOrScannedIDs.contains($0.id) && seenFamilyIDs.insert($0.id).inserted
                    && seenFamilyNames.insert($0.name.lowercased()).inserted
            }
            .map { fg in
                Game(id: fg.id, name: fg.name, source: .steam, installDir: "",
                    sizeBytes: 0, isInstalled: false,
                    imageURL: SteamLibraryService.coverURL(forAppID: fg.id), isFamilyShared: true)
            }
        let merged = (scannedGames + placeholders + familyPlaceholders).map(withStats)
        games = stampFirstSeen(merged).sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    // Records when each game first appeared so the "New" ribbon only marks genuinely
    // new arrivals — not the whole library on first run (that batch is backfilled as
    // "already seen"). Stored in UserDefaults as [gameKey: unix-seconds].
    private func stampFirstSeen(_ list: [Game]) -> [Game] {
        let key = "libraryFirstSeen"
        var seen = (UserDefaults.standard.dictionary(forKey: key) as? [String: Double]) ?? [:]
        let firstRun = seen.isEmpty
        let now = Date().timeIntervalSince1970
        var changed = false
        for g in list {
            let k = "\(g.source.rawValue):\(g.id)"
            if seen[k] == nil { seen[k] = firstRun ? 0 : now; changed = true }
        }
        if changed { UserDefaults.standard.set(seen, forKey: key) }
        return list.map { g in
            var g = g
            if let t = seen["\(g.source.rawValue):\(g.id)"], t > 0 { g.addedAt = Date(timeIntervalSince1970: t) }
            return g
        }
    }

    private func scanSteamGames() -> [Game] {
        var games: [Game] = []
        var seenIDs = Set<String>()
        let fm = FileManager.default

        if fm.fileExists(atPath: steamAppsDir.path) {
            let enumerator = fm.enumerator(atPath: steamAppsDir.path)
            while let file = enumerator?.nextObject() as? String {
                enumerator?.skipDescendants()
                guard file.hasPrefix("appmanifest_"), file.hasSuffix(".acf") else { continue }

                let manifestPath = steamAppsDir.appendingPathComponent(file).path
                guard let content = try? String(contentsOfFile: manifestPath, encoding: .utf8) else { continue }

                let name = vdfGet(content, key: "name") ?? "Unknown"
                let appid = vdfGet(content, key: "appid") ?? ""
                let installdir = vdfGet(content, key: "installdir") ?? ""
                let sizeStr = vdfGet(content, key: "SizeOnDisk") ?? "0"
                let size = Int64(sizeStr) ?? 0

                // Skip redistributables
                if name.contains("Redistributable") || name.contains("Proton") { continue }

                let gameDir = steamAppsDir
                    .appendingPathComponent("common")
                    .appendingPathComponent(installdir)

                games.append(Game(
                    id: appid,
                    name: name,
                    source: .steam,
                    installDir: gameDir.path,
                    sizeBytes: size,
                    isInstalled: fm.fileExists(atPath: gameDir.path)
                ))
                seenIDs.insert(appid)
            }
        }

        // Games Mist installed itself via DepotDownloader don't have a Steam-format
        // appmanifest.acf, so they're tracked separately — merge those in too.
        for g in MistManifest.installedGames(steamAppsDir: steamAppsDir) where !seenIDs.contains(g.id) {
            games.append(g)
            seenIDs.insert(g.id)
        }

        return games
    }

    // Owned-but-not-yet-installed Steam games (from the Web API) so they show up in
    // the library with an "Install" button, matching how Epic games already work.
    func applyOwnedSteamGames(_ owned: [OwnedGame]) {
        ownedSteamGames = owned
        recomputeGames()
    }

    // Games shared into this account's Steam Family library (see RelayManager.familyLibrary).
    func applyFamilyLibraryGames(_ shared: [FamilySharedGame]) {
        familySharedGames = shared
        recomputeGames()
    }

    // Handles both games Mist installed itself (tracked in mist_manifest.json,
    // the common case) and games with a real Steam-format appmanifest.acf (from
    // the legacy OLD/ CLI path) — whichever is present gets cleaned up.
    func uninstallSteamGame(_ game: Game) {
        let fm = FileManager.default
        MistManifest.remove(appid: game.id, steamAppsDir: steamAppsDir)
        let acf = steamAppsDir.appendingPathComponent("appmanifest_\(game.id).acf")
        try? fm.removeItem(at: acf)
        let folder = game.installDir
        scan()
        guard !folder.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            try? FileManager.default.removeItem(atPath: folder)
        }
    }

    private func scanEpicGames() -> [Game] {
        var games: [Game] = []
        let fm = FileManager.default

        // legendary isn't bundled — it's an optional, separately-installed CLI for
        // Epic support. If it's missing, Process.run() throws (silently swallowed by
        // try?), but reading from the pipe afterward then hangs forever waiting for a
        // process that never started, since nothing ever closes the write end. That
        // hang blocks scan() indefinitely, which also silently prevents the Steam
        // side of this same scan from ever completing — bail out early instead.
        guard fm.isExecutableFile(atPath: legendaryPath) else { return games }
        let epicUser = fm.homeDirectoryForCurrentUser.appendingPathComponent(".config/legendary/user.json")
        guard fm.fileExists(atPath: epicUser.path) else { return games }

        // 1. Get all owned games from legendary (includes uninstalled)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: legendaryPath)
        proc.arguments = ["list", "--platform", "Windows", "--json"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
        // Read BEFORE waitUntilExit to avoid pipe buffer deadlock
        let outData = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        // 2. Get installed games for cross-reference
        var installedApps: [String: [String: Any]] = [:]
        let installedPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/legendary/installed.json")
        if let installedData = try? Data(contentsOf: installedPath),
           let installedJson = try? JSONSerialization.jsonObject(with: installedData) as? [String: Any] {
            for (key, val) in installedJson {
                if let info = val as? [String: Any] {
                    installedApps[key] = info
                }
            }
        }

        // 3. Parse owned games list
        if let jsonArray = try? JSONSerialization.jsonObject(with: outData) as? [[String: Any]] {
            for entry in jsonArray {
                let metadata = entry["metadata"] as? [String: Any] ?? [:]
                let appName = entry["app_name"] as? String ?? ""
                let title = entry["app_title"] as? String
                    ?? metadata["title"] as? String
                    ?? appName

                // Skip DLCs and add-ons
                if let mainGameList = metadata["mainGameItemList"] as? [[String: Any]], !mainGameList.isEmpty {
                    // This is likely a DLC
                    if let categories = metadata["categories"] as? [[String: String]] {
                        let isDLC = categories.contains { $0["path"] == "addons" || $0["path"] == "dlc" }
                        if isDLC { continue }
                    }
                }

                // Extract cover art URL (prefer tall portrait, fall back to wide box)
                var imageURL = ""
                if let keyImages = metadata["keyImages"] as? [[String: Any]] {
                    let tall = keyImages.first { ($0["type"] as? String) == "DieselGameBoxTall" }
                    let wide = keyImages.first { ($0["type"] as? String) == "DieselGameBox" }
                    let thumb = keyImages.first { ($0["type"] as? String) == "Thumbnail" }
                    imageURL = (tall ?? wide ?? thumb)?["url"] as? String ?? ""
                }

                let installed = installedApps[appName]
                let installPath = installed?["install_path"] as? String ?? ""
                let installSize = installed?["install_size"] as? Int64 ?? 0
                // Game is installed if legendary tracks it — the directory should exist
                let isInstalled = installed != nil && !installPath.isEmpty

                games.append(Game(
                    id: appName,
                    name: title,
                    source: .epic,
                    installDir: installPath,
                    sizeBytes: installSize,
                    isInstalled: isInstalled,
                    imageURL: imageURL
                ))
            }
        }

        return games
    }

    private func detectAntiCheat(game: inout Game) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: game.installDir) else { return }

        let gameURL = URL(fileURLWithPath: game.installDir)

        // Recursively search for anti-cheat files (max depth 4)
        if let enumerator = fm.enumerator(at: gameURL, includingPropertiesForKeys: nil,
                                           options: [.skipsHiddenFiles]) {
            var depth = 0
            while let fileURL = enumerator.nextObject() as? URL {
                // Approximate depth limit
                let components = fileURL.pathComponents.count - gameURL.pathComponents.count
                if components > 4 {
                    enumerator.skipDescendants()
                    continue
                }

                let filename = fileURL.lastPathComponent.lowercased()

                if filename.contains("easyanticheat") || filename.contains("eac") {
                    if filename.contains("eos_setup") || filename.contains("_eos") {
                        game.antiCheat = .eacEOS
                    } else if game.antiCheat == .none {
                        game.antiCheat = .eacLegacy
                    }
                    if filename == "easyanticheat_x64.so" {
                        game.hasLinuxEAC = true
                    }
                }

                if filename.contains("battleye") || filename.contains("beservice") {
                    game.antiCheat = .battleye
                }

                depth += 1
                if depth > 5000 { break } // safety limit
            }
        }
    }

    private func vdfGet(_ content: String, key: String) -> String? {
        let pattern = "\"\(key)\"\\s*\"([^\"]*)\""
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return nil
        }
        let range = NSRange(content.startIndex..., in: content)
        if let match = regex.firstMatch(in: content, range: range) {
            if let valueRange = Range(match.range(at: 1), in: content) {
                return String(content[valueRange])
            }
        }
        return nil
    }
}

// MARK: - Steam Login (native QR / password, no Wine or embedded browser)
//
// Runs Valve's public IAuthenticationService directly over HTTPS — the same
// mechanism the Steam Mobile app and steamcommunity.com's own login page use.
// This gets us an instant native login window (matching GameHub's UX) without
// ever needing to render Steam's real client under Wine, which is what all the
// CEF/websocket rendering trouble was about.

struct SteamAuthError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private struct SteamAuthSession: Codable {
    var accountName: String
    var steamID: String
    var refreshToken: String
    // Issued directly by PollAuthSessionStatus at login time. Steam access tokens
    // last ~1 day, which comfortably covers a session — using this instead of
    // separately re-minting one via GenerateAccessTokenForApp avoids that endpoint's
    // audience-scope quirk entirely for as long as this token is still valid.
    var accessToken: String
}

final class SteamAuthManager: ObservableObject {
    @Published var isLoggedIn = false
    @Published var accountName: String = ""
    @Published var steamID: String = ""
    // Real persona name + avatar for the sidebar footer, fetched over the relay
    // (see RelayManager.persona()) — best-effort, so these silently stay empty
    // on failure rather than showing an error; the initials-circle placeholder
    // already covers that case.
    @Published var personaName: String = ""
    @Published var avatarURL: URL?
    @Published var qrChallengeURL: String?
    // When the current QR challenge will proactively refresh (see
    // qrLifetimeSeconds) — drives a countdown border around the code itself,
    // so it's visible that a fresh scan is coming rather than the code just
    // silently swapping out.
    @Published var qrExpiresAt: Date?
    @Published var qrStatusText: String = ""
    @Published var isPolling = false
    @Published var errorText: String?
    // Username/password sign-in — for accounts without the Steam Mobile app to
    // scan a QR code with. Non-nil while Steam is asking for a Guard code
    // (email or mobile authenticator) before it'll confirm the session.
    @Published var guardCodeType: Int?
    @Published var isSubmittingCredentials = false

    private var pollTask: Task<Void, Never>?
    private var pendingClientID: String?
    private var pendingRequestID: String?
    private var pendingInterval: Double = 5
    private var pendingSteamID: String?
    private static let apiBase = "https://api.steampowered.com/IAuthenticationService"
    // Plain file, not Keychain: Keychain access is tied to the app's code signature,
    // and Mist is ad-hoc signed (no stable Developer ID identity). Every rebuild
    // re-signs it with a different signature, so macOS treats it as "a different app"
    // and re-prompts for Keychain access on every single launch after a rebuild.
    private static let sessionFileURL = MistEnv.supportDir.appendingPathComponent("steam_session.json")

    init() {
        loadSession()
    }

    // MARK: Session persistence

    private func saveSession(_ session: SteamAuthSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }
        try? FileManager.default.createDirectory(at: MistEnv.supportDir, withIntermediateDirectories: true)
        try? data.write(to: Self.sessionFileURL)
        // Owner read/write only — this file holds a bearer credential (Steam refresh
        // token), so it shouldn't be world-readable like a normal file defaults to.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                               ofItemAtPath: Self.sessionFileURL.path)
    }

    private func loadRawSession() -> SteamAuthSession? {
        guard let data = try? Data(contentsOf: Self.sessionFileURL) else { return nil }
        return try? JSONDecoder().decode(SteamAuthSession.self, from: data)
    }

    private func loadSession() {
        guard let session = loadRawSession() else { return }
        accountName = session.accountName
        steamID = session.steamID
        isLoggedIn = true
    }

    func logOut() {
        try? FileManager.default.removeItem(at: Self.sessionFileURL)
        isLoggedIn = false
        accountName = ""
        steamID = ""
        personaName = ""
        avatarURL = nil
    }

    // MARK: QR login

    private struct QRBegin {
        let clientID: String
        let challengeURL: String
        let requestID: String
        let interval: Double
    }

    // Steam's QR challenge has its own server-side TTL well under our ~15-minute
    // polling ceiling — the code visibly goes stale (Steam Mobile rejects it with
    // "failed to load QR info") long before that. Worse, PollAuthSessionStatus
    // doesn't reliably surface that expiry as an error either — a poll against an
    // expired challenge just quietly keeps returning "still pending" — so relying
    // on pollUntilConfirmed to *notice* expiry doesn't actually work in practice;
    // it would only ever time out after the full 900s ceiling, long after the
    // code was already visibly dead. Instead, race the poll against our own
    // client-side timer set well under Steam's real TTL, and treat that timer
    // firing as "expired" ourselves — a proactive refresh instead of a reactive
    // one. Auto-restarting (rather than just showing a dead code with an error)
    // matches how Steam's own QR login UIs behave. Capped so a persistent
    // failure (network down, etc.) doesn't loop forever silently.
    private var autoRestartCount = 0
    private static let maxAutoRestarts = 5
    static let qrLifetimeSeconds: UInt64 = 110

    func startQRLogin(isAutoRestart: Bool = false) {
        stopPolling()
        if !isAutoRestart { autoRestartCount = 0 }
        errorText = nil
        qrChallengeURL = nil
        qrExpiresAt = nil
        qrStatusText = "Generating QR code…"
        pollTask = Task {
            do {
                let begin = try await beginAuthSessionViaQR()
                await MainActor.run {
                    self.qrChallengeURL = begin.challengeURL
                    self.qrExpiresAt = Date().addingTimeInterval(TimeInterval(Self.qrLifetimeSeconds))
                    self.qrStatusText = "Scan with the Steam Mobile app"
                }
                try await pollUntilConfirmedOrQRExpiry(clientID: begin.clientID, requestID: begin.requestID,
                                                       interval: begin.interval)
                self.autoRestartCount = 0
            } catch is CancellationError {
                // expected on stopPolling()/view teardown
            } catch {
                let expired = (error as? SteamAuthError)?.message.localizedCaseInsensitiveContains("expired") == true
                if expired && self.autoRestartCount < Self.maxAutoRestarts {
                    self.autoRestartCount += 1
                    await MainActor.run { self.qrStatusText = "Code expired — refreshing…" }
                    self.startQRLogin(isAutoRestart: true)
                } else {
                    await MainActor.run {
                        self.errorText = error.localizedDescription
                        self.qrStatusText = ""
                    }
                }
            }
        }
    }

    // Whichever finishes first wins: a real confirmation (pollUntilConfirmed
    // returns), a real failure (it throws), or our own proactive expiry timer.
    // Exiting the task group cancels whichever side didn't win.
    private func pollUntilConfirmedOrQRExpiry(clientID: String, requestID: String, interval: Double) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await self.pollUntilConfirmed(clientID: clientID, requestID: requestID, interval: interval) }
            group.addTask {
                try await Task.sleep(nanoseconds: Self.qrLifetimeSeconds * 1_000_000_000)
                throw SteamAuthError(message: "QR code expired. Try again.")
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    private func beginAuthSessionViaQR() async throws -> QRBegin {
        var request = URLRequest(url: URL(string: "\(Self.apiBase)/BeginAuthSessionViaQR/v1/")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let deviceName = Host.current().localizedName ?? "Mist"
        let encodedName = deviceName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "Mist"
        // platform_type=1 (SteamClient) — this is the device requesting login (us),
        // not the device confirming it (the phone), so this should stay SteamClient
        // regardless of scope quirks below; platform_type=3 (MobileApp) broke the QR
        // flow itself (Steam Mobile reported "sign in request expired" right after
        // confirming), since this device isn't actually a phone.
        //
        // persistence=1 (ESessionPersistence_Persistent) is REQUIRED for the refresh
        // token to be reusable across multiple client-protocol logons. Without it
        // Steam issues an ephemeral token that dies after a single CM logon (and even
        // its renewal is then AccessDenied) — which is fine for Mist's own one-shot
        // Web-API use, but breaks anything that logs into Steam's CM repeatedly with
        // it (game downloads, the achievement relay). DepotDownloader sets the same
        // flag (IsPersistentSession=true), which is why its session survives reuse.
        request.httpBody = "device_friendly_name=\(encodedName)&platform_type=1&persistence=1".data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SteamAuthError(message: "Steam login request failed (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)).")
        }
        struct Resp: Decodable {
            struct Inner: Decodable {
                let client_id: String
                let challenge_url: String
                let request_id: String
                let interval: Double
            }
            let response: Inner
        }
        let decoded = try JSONDecoder().decode(Resp.self, from: data)
        return QRBegin(clientID: decoded.response.client_id, challengeURL: decoded.response.challenge_url,
                       requestID: decoded.response.request_id, interval: decoded.response.interval)
    }

    // MARK: Username/password login (no phone required)
    //
    // Same underlying IAuthenticationService flow the QR path uses, just started
    // a different way: encrypt the password with Steam's per-account RSA key,
    // submit it, then — if Steam asks for a Guard code (email or mobile
    // authenticator) — collect one and confirm, before falling into the exact
    // same pollUntilConfirmed the QR flow already uses to pick up the resulting
    // refresh token.

    private struct CredentialsBegin {
        let clientID: String
        let requestID: String
        let interval: Double
        let steamID: String
        let guardType: Int?   // nil = Steam needs no extra confirmation
    }

    // Form-urlencoded bodies need +, /, = escaped (they're part of base64, but
    // are each meaningful in a form body — + means space, = and & are
    // delimiters) — CharacterSet.urlQueryAllowed permits all three through
    // unescaped since they're valid in a URL query, which silently corrupts an
    // encrypted-password value. Encode against the RFC 3986 unreserved set
    // instead, which is unambiguous both as a URL and inside a form body.
    private static func formEncoded(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private static func dataFromHex(_ hex: String) -> Data? {
        var hex = hex
        if hex.count % 2 != 0 { hex = "0" + hex }
        var data = Data()
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            guard let byte = UInt8(hex[idx..<next], radix: 16) else { return nil }
            data.append(byte)
            idx = next
        }
        return data
    }

    // Steam hands back a raw RSA modulus/exponent pair (hex), not a certificate —
    // SecKeyCreateWithData wants that as a DER-encoded PKCS#1 RSAPublicKey
    // (SEQUENCE of two INTEGERs), so it has to be built by hand here.
    private static func rsaPublicKey(modulusHex: String, exponentHex: String) -> SecKey? {
        guard let modulus = dataFromHex(modulusHex), let exponent = dataFromHex(exponentHex) else { return nil }

        func derLength(_ length: Int) -> Data {
            if length < 0x80 { return Data([UInt8(length)]) }
            var bytes = [UInt8](); var len = length
            while len > 0 { bytes.insert(UInt8(len & 0xff), at: 0); len >>= 8 }
            return Data([0x80 | UInt8(bytes.count)] + bytes)
        }
        func derInteger(_ raw: Data) -> Data {
            var bytes = [UInt8](raw)
            while bytes.count > 1 && bytes[0] == 0 && bytes[1] < 0x80 { bytes.removeFirst() }
            if let first = bytes.first, first >= 0x80 { bytes.insert(0, at: 0) }  // stay a positive INTEGER
            var out = Data([0x02]); out.append(derLength(bytes.count)); out.append(contentsOf: bytes)
            return out
        }

        var body = Data()
        body.append(derInteger(modulus))
        body.append(derInteger(exponent))
        var der = Data([0x30]); der.append(derLength(body.count)); der.append(body)

        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
        ]
        return SecKeyCreateWithData(der as CFData, attrs as CFDictionary, nil)
    }

    func startCredentialsLogin(username: String, password: String) {
        stopPolling()
        errorText = nil
        guardCodeType = nil
        isSubmittingCredentials = true
        pollTask = Task {
            do {
                let begin = try await beginAuthSessionViaCredentials(username: username, password: password)
                pendingClientID = begin.clientID
                pendingRequestID = begin.requestID
                pendingInterval = begin.interval
                pendingSteamID = begin.steamID
                if let guardType = begin.guardType {
                    await MainActor.run {
                        self.guardCodeType = guardType
                        self.isSubmittingCredentials = false
                    }
                    return
                }
                await MainActor.run { self.isSubmittingCredentials = false }
                try await pollUntilConfirmed(clientID: begin.clientID, requestID: begin.requestID, interval: begin.interval)
            } catch is CancellationError {
                // expected on stopPolling()/view teardown
            } catch {
                await MainActor.run {
                    self.errorText = error.localizedDescription
                    self.isSubmittingCredentials = false
                }
            }
        }
    }

    func submitGuardCode(_ code: String) {
        guard let clientID = pendingClientID, let steamID = pendingSteamID else { return }
        let requestID = pendingRequestID ?? ""
        let interval = pendingInterval
        let codeType = guardCodeType ?? 2
        isSubmittingCredentials = true
        errorText = nil
        pollTask = Task {
            do {
                try await updateAuthSessionWithGuardCode(clientID: clientID, steamID: steamID, code: code, codeType: codeType)
                // Submitting the code only hands it to Steam for verification —
                // the login isn't actually confirmed until polling below succeeds
                // (which sets isLoggedIn and switches the view away on its own).
                // Clearing guardCodeType/isSubmittingCredentials here, before that
                // happens, flips SteamCredentialsForm back to a blank username/
                // password prompt while confirmation is still in flight — if
                // polling then fails, the user is left looking at an empty form
                // with no visible error, indistinguishable from "it just didn't work".
                try await pollUntilConfirmed(clientID: clientID, requestID: requestID, interval: interval)
            } catch is CancellationError {
            } catch {
                await MainActor.run {
                    self.errorText = error.localizedDescription
                    self.isSubmittingCredentials = false
                }
            }
        }
    }

    private func beginAuthSessionViaCredentials(username: String, password: String) async throws -> CredentialsBegin {
        let encodedUsername = username.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? username
        guard let keyURL = URL(string: "\(Self.apiBase)/GetPasswordRSAPublicKey/v1/?account_name=\(encodedUsername)") else {
            throw SteamAuthError(message: "Couldn't build a sign-in request.")
        }
        let (keyData, keyResponse) = try await URLSession.shared.data(from: keyURL)
        guard let keyHTTP = keyResponse as? HTTPURLResponse, keyHTTP.statusCode == 200 else {
            throw SteamAuthError(message: "Couldn't reach Steam to sign in.")
        }
        struct KeyResp: Decodable {
            struct Inner: Decodable { let publickey_mod: String; let publickey_exp: String; let timestamp: String }
            let response: Inner
        }
        guard let key = try? JSONDecoder().decode(KeyResp.self, from: keyData) else {
            throw SteamAuthError(message: "That doesn't look like a valid Steam account.")
        }
        guard let secKey = Self.rsaPublicKey(modulusHex: key.response.publickey_mod, exponentHex: key.response.publickey_exp) else {
            throw SteamAuthError(message: "Couldn't prepare a secure sign-in.")
        }
        guard let passwordData = password.data(using: .utf8),
              let encrypted = SecKeyCreateEncryptedData(secKey, .rsaEncryptionPKCS1, passwordData as CFData, nil) as Data? else {
            throw SteamAuthError(message: "Couldn't encrypt your password.")
        }

        var request = URLRequest(url: URL(string: "\(Self.apiBase)/BeginAuthSessionViaCredentials/v1/")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let deviceName = Host.current().localizedName ?? "Mist"
        let body = "account_name=\(Self.formEncoded(username))" +
            "&encrypted_password=\(Self.formEncoded(encrypted.base64EncodedString()))" +
            "&encryption_timestamp=\(key.response.timestamp)" +
            "&remember_login=true&persistence=1&platform_type=1&website_id=Client" +
            "&device_friendly_name=\(Self.formEncoded(deviceName))"
        request.httpBody = body.data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SteamAuthError(message: "Incorrect Steam username or password.")
        }
        struct Resp: Decodable {
            struct Confirmation: Decodable { let confirmation_type: Int }
            struct Inner: Decodable {
                let client_id: String
                let request_id: String
                let interval: Double
                let steamid: String
                let allowed_confirmations: [Confirmation]?
            }
            let response: Inner
        }
        guard let decoded = try? JSONDecoder().decode(Resp.self, from: data) else {
            throw SteamAuthError(message: "Steam's sign-in response was unreadable.")
        }
        // confirmation_type: 1=None, 2=EmailCode, 3=DeviceCode (mobile authenticator
        // TOTP), 4=DeviceConfirmation (an app push, same shape as the QR flow) —
        // only the two code-entry types need a follow-up from us here.
        let guardType = decoded.response.allowed_confirmations?
            .first { $0.confirmation_type == 2 || $0.confirmation_type == 3 }?.confirmation_type
        return CredentialsBegin(clientID: decoded.response.client_id, requestID: decoded.response.request_id,
                                interval: decoded.response.interval, steamID: decoded.response.steamid, guardType: guardType)
    }

    private func updateAuthSessionWithGuardCode(clientID: String, steamID: String, code: String, codeType: Int) async throws {
        var request = URLRequest(url: URL(string: "\(Self.apiBase)/UpdateAuthSessionWithSteamGuardCode/v1/")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = "client_id=\(clientID)&steamid=\(steamID)&code=\(Self.formEncoded(code))&code_type=\(codeType)"
        request.httpBody = body.data(using: .utf8)
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SteamAuthError(message: "That code didn't work. Try again.")
        }
    }

    private func pollUntilConfirmed(clientID: String, requestID: String, interval: Double) async throws {
        await MainActor.run { self.isPolling = true }
        defer { Task { @MainActor in self.isPolling = false } }

        // ~15 minutes at the server-specified interval before giving up.
        let maxAttempts = max(1, Int(900 / max(interval, 1)))
        for _ in 0..<maxAttempts {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))

            var request = URLRequest(url: URL(string: "\(Self.apiBase)/PollAuthSessionStatus/v1/")!)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = "client_id=\(clientID)&request_id=\(requestID)".data(using: .utf8)
            let (data, _) = try await URLSession.shared.data(for: request)

            struct Resp: Decodable {
                struct Inner: Decodable {
                    let refresh_token: String?
                    let access_token: String?
                    let account_name: String?
                    let had_remote_interaction: Bool?
                }
                let response: Inner
            }
            let decoded = try? JSONDecoder().decode(Resp.self, from: data)
            if let refreshToken = decoded?.response.refresh_token {
                let name = decoded?.response.account_name ?? "Steam User"
                let sid = Self.steamID(fromJWT: refreshToken) ?? ""
                let accessToken = decoded?.response.access_token ?? ""
                await MainActor.run {
                    self.saveSession(SteamAuthSession(accountName: name, steamID: sid,
                                                      refreshToken: refreshToken, accessToken: accessToken))
                    self.accountName = name
                    self.steamID = sid
                    self.isLoggedIn = true
                    self.qrChallengeURL = nil
                    self.qrExpiresAt = nil
                    self.qrStatusText = "Logged in as \(name)!"
                    self.guardCodeType = nil
                    self.isSubmittingCredentials = false
                }
                return
            }
            if decoded?.response.had_remote_interaction == true {
                await MainActor.run { self.qrStatusText = "Confirm on your phone…" }
            }
        }
        throw SteamAuthError(message: "QR code expired. Try again.")
    }

    // Steam refresh tokens are JWTs; the steamid is the "sub" claim in the
    // (unsigned-here, unverified) payload segment — fine since we only read our
    // own freshly-issued token, we don't trust a token from elsewhere.
    private static func steamID(fromJWT token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = String(parts[1]).replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sub = json["sub"] as? String else { return nil }
        return sub
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        isPolling = false
    }

    // Refresh tokens last ~1 year; access tokens ~1 day. Web API calls that need an
    // access_token (e.g. GetOwnedGames) mint one fresh from the stored refresh token
    // via this endpoint rather than persisting a short-lived token ourselves.
    // Prefers the access_token Steam issued directly at login time (valid ~1 day) —
    // only re-mints one via GenerateAccessTokenForApp if we don't have that (shouldn't
    // normally happen) or it's been rejected by a caller.
    func mintAccessToken(forceRenew: Bool = false) async throws -> String {
        guard let session = loadRawSession() else {
            throw SteamAuthError(message: "Not logged in.")
        }
        if !forceRenew && !session.accessToken.isEmpty {
            return session.accessToken
        }

        var request = URLRequest(url: URL(string: "\(Self.apiBase)/GenerateAccessTokenForApp/v1/")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = "refresh_token=\(session.refreshToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")&steamid=\(session.steamID)"
        request.httpBody = body.data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SteamAuthError(message: "Could not refresh Steam session (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)). Try logging in again.")
        }
        struct Resp: Decodable {
            struct Inner: Decodable { let access_token: String? }
            let response: Inner
        }
        guard let decoded = try? JSONDecoder().decode(Resp.self, from: data),
              let token = decoded.response.access_token else {
            throw SteamAuthError(message: "Steam session expired. Please log in again.")
        }
        var updated = session
        updated.accessToken = token
        saveSession(updated)
        return token
    }
}

func steamQRCodeImage(from string: String) -> NSImage? {
    let context = CIContext()
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(string.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage else { return nil }
    let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
    guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
    return NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
}

// MARK: - Steam Owned Games (Web API)

struct OwnedGame: Identifiable, Hashable {
    let id: String  // appid
    let name: String
    let playtimeForever: Int
    let coverURL: String
    var lastPlayed: Int = 0   // unix seconds, 0 if never
}

enum SteamLibraryService {
    static func fetchOwnedGames(accessToken: String, steamID: String) async throws -> [OwnedGame] {
        var comps = URLComponents(string: "https://api.steampowered.com/IPlayerService/GetOwnedGames/v1/")!
        comps.queryItems = [
            URLQueryItem(name: "steamid", value: steamID),
            URLQueryItem(name: "access_token", value: accessToken),
            URLQueryItem(name: "include_appinfo", value: "1"),
            URLQueryItem(name: "include_played_free_games", value: "1"),
            URLQueryItem(name: "format", value: "json"),
        ]
        let (data, response) = try await URLSession.shared.data(from: comps.url!)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SteamAuthError(message: "Could not fetch your Steam library (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)).")
        }
        struct Resp: Decodable {
            struct Game: Decodable {
                let appid: Int
                let name: String?
                let playtime_forever: Int?
            }
            struct Inner: Decodable { let games: [Game]? }
            let response: Inner
        }
        let decoded = try JSONDecoder().decode(Resp.self, from: data)
        return (decoded.response.games ?? []).map { g in
            OwnedGame(id: String(g.appid), name: g.name ?? "Unknown App \(g.appid)",
                     playtimeForever: g.playtime_forever ?? 0, coverURL: coverURL(forAppID: String(g.appid)))
        }
    }

    // Steam's own library "capsule" art, keyed purely by appid (no per-game hash
    // needed) — much higher resolution than GetOwnedGames' tiny 32x32 img_icon_url,
    // and matches what the real Steam client's library shows. Deterministic from the
    // appid alone, so it can be reconstructed anywhere a Game needs one (e.g. for
    // Mist-installed games, which don't come from this API response at all).
    static func coverURL(forAppID appid: String) -> String {
        "https://cdn.cloudflare.steamstatic.com/steam/apps/\(appid)/library_600x900.jpg"
    }

    // Wide "hero" art for the game detail banner — much more dramatic than the
    // store's 460x215 header.jpg, same deterministic-from-appid pattern as the
    // library capsule above.
    static func heroURL(forAppID appid: String) -> String {
        "https://cdn.cloudflare.steamstatic.com/steam/apps/\(appid)/library_hero.jpg"
    }

    // This game's achievement list + the user's unlock status, read over Steam's
    // client protocol by the bundled AchievementRelay helper — powered by Mist's
    // single QR login (no Steam Web API key, no Steam client running). See
    // RelayManager. The old ISteamUserStats/GetPlayerAchievements path needed a
    // separate Web API key because it rejects the user access_token; the client
    // protocol has no such restriction.
    static func fetchAchievements(appid: String, steamID: String) async throws -> [SteamAchievement] {
        try await RelayManager.achievements(appid: appid)
    }

    // Global unlock rarity — what fraction of ALL owners have each achievement.
    // Public, keyless. Keyed by apiname, so it joins directly onto the per-user
    // list from fetchAchievements. Returns [apiname: percent].
    static func fetchGlobalAchievementPercents(appid: String) async -> [String: Double] {
        var comps = URLComponents(string: "https://api.steampowered.com/ISteamUserStats/GetGlobalAchievementPercentagesForApp/v2/")!
        comps.queryItems = [URLQueryItem(name: "gameid", value: appid)]
        guard let url = comps.url,
              let (data, response) = try? await URLSession.shared.data(from: url),
              let http = response as? HTTPURLResponse, http.statusCode == 200 else { return [:] }
        struct Resp: Decodable {
            struct Entry: Decodable { let name: String; let percent: Double }
            struct Inner: Decodable { let achievements: [Entry]? }
            let achievementpercentages: Inner?
        }
        guard let decoded = try? JSONDecoder().decode(Resp.self, from: data) else { return [:] }
        var map: [String: Double] = [:]
        for e in decoded.achievementpercentages?.achievements ?? [] { map[e.name] = e.percent }
        return map
    }

    // Real achievement icons. Steam's client-protocol schema (what the relay reads
    // for viewing/unlocking) carries only name/description/hidden — no icon fields
    // at all, confirmed by dumping a live schema — and the Web API's schema
    // endpoint that DOES include icons (ISteamUserStats/GetSchemaForGame) requires
    // a per-developer Web API key, which Mist deliberately doesn't ask users for.
    // The public, keyless community stats page lists the same game's achievements
    // with real icon URLs, in the same order the schema defines them in — so we
    // scrape that ordering and zip it onto the relay's list positionally. Global,
    // not per-user (same icon for everyone), so this needs no login either.
    static func fetchAchievementIcons(appid: String) async -> [String] {
        guard let url = URL(string: "https://steamcommunity.com/stats/\(appid)/achievements/"),
              let (data, response) = try? await URLSession.shared.data(from: url),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let html = String(data: data, encoding: .utf8) else { return [] }
        // Each achievement row embeds one icon <img src="https://.../community_assets/images/apps/<appid>/<hash>.jpg">.
        guard let regex = try? NSRegularExpression(
            pattern: #"https://[^"']+/community_assets/images/apps/\#(appid)/[a-fA-F0-9]+\.jpg"#
        ) else { return [] }
        let ns = html as NSString
        var urls: [String] = []
        var seen = Set<String>()
        for m in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let u = ns.substring(with: m.range)
            if seen.insert(u).inserted { urls.append(u) }
        }
        return urls
    }

    // Browse an app's Workshop. Uses the logged-in user's access_token (the same
    // webapi token GetOwnedGames/GetPlayerAchievements accept). If Steam rejects
    // it, throws — the caller keeps the manual URL/ID install path as a fallback.
    // query_type 3 = RankedByTrend (what the Workshop "Popular" tab shows).
    static func fetchWorkshopItems(appid: String, accessToken: String, page: Int = 1,
                                   search: String = "") async throws -> [WorkshopBrowseItem] {
        var comps = URLComponents(string: "https://api.steampowered.com/IPublishedFileService/QueryFiles/v1/")!
        var items = [
            URLQueryItem(name: "access_token", value: accessToken),
            URLQueryItem(name: "appid", value: appid),
            URLQueryItem(name: "numperpage", value: "30"),
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "query_type", value: search.isEmpty ? "3" : "12"),
            URLQueryItem(name: "return_metadata", value: "true"),
            URLQueryItem(name: "return_previews", value: "true"),
            URLQueryItem(name: "return_short_description", value: "true"),
            URLQueryItem(name: "filetype", value: "0"),
        ]
        if !search.isEmpty { items.append(URLQueryItem(name: "search_text", value: search)) }
        comps.queryItems = items
        let (data, response) = try await URLSession.shared.data(from: comps.url!)
        guard let http = response as? HTTPURLResponse else {
            throw SteamAuthError(message: "Couldn't reach the Steam Workshop.")
        }
        guard http.statusCode == 200 else {
            throw SteamAuthError(message: "Steam wouldn't authorize a Workshop search (HTTP \(http.statusCode)). You can still install items by ID below.")
        }
        struct Resp: Decodable {
            struct Inner: Decodable { let publishedfiledetails: [WorkshopBrowseItem]? }
            let response: Inner?
        }
        let decoded = try JSONDecoder().decode(Resp.self, from: data)
        // Only items that actually resolved (result == 1) and aren't hidden.
        return (decoded.response?.publishedfiledetails ?? []).filter { $0.result == 1 }
    }

    // Search the whole Steam catalog — not just what the user owns — so Mist can
    // show games to browse/wishlist even if they're not installed or owned. Public,
    // keyless; the same endpoint store.steampowered.com's own search box calls.
    static func searchStore(query: String) async throws -> [StoreSearchResult] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        var comps = URLComponents(string: "https://store.steampowered.com/api/storesearch/")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "cc", value: "us"),
            URLQueryItem(name: "l", value: "english"),
        ]
        let (data, response) = try await URLSession.shared.data(from: comps.url!)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SteamAuthError(message: "Couldn't reach the Steam store.")
        }
        struct Resp: Decodable { let items: [StoreSearchResult] }
        return try JSONDecoder().decode(Resp.self, from: data).items
    }

    // Keyless public endpoint the store's own front page uses to fill Specials/Top
    // Sellers/New Releases/Coming Soon shelves — so the Store tab has real content
    // before you type anything, instead of a dead search bar.
    static func fetchFeaturedCategories() async throws -> [FeaturedCategory] {
        var comps = URLComponents(string: "https://store.steampowered.com/api/featuredcategories")!
        comps.queryItems = [URLQueryItem(name: "cc", value: "us"), URLQueryItem(name: "l", value: "english")]
        let (data, response) = try await URLSession.shared.data(from: comps.url!)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SteamAuthError(message: "Couldn't reach the Steam store.")
        }
        let decoded = try JSONDecoder().decode(FeaturedCategoriesResponse.self, from: data)
        return [decoded.specials, decoded.top_sellers, decoded.new_releases, decoded.coming_soon].compactMap { $0 }
    }

    // Public store metadata (description, tags) — no login needed, same endpoint
    // the store page itself uses.
    static func fetchAppDetails(appid: String) async throws -> SteamAppDetails {
        var comps = URLComponents(string: "https://store.steampowered.com/api/appdetails")!
        comps.queryItems = [
            URLQueryItem(name: "appids", value: appid),
            URLQueryItem(name: "l", value: "english"),
        ]
        let (data, response) = try await URLSession.shared.data(from: comps.url!)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SteamAuthError(message: "Couldn't load the store page for this game.")
        }
        struct Wrapper: Decodable { let success: Bool; let data: SteamAppDetails? }
        let decoded = try JSONDecoder().decode([String: Wrapper].self, from: data)
        guard let wrapper = decoded[appid], wrapper.success, let details = wrapper.data else {
            throw SteamAuthError(message: "No store page found for this game.")
        }
        return details
    }
}

struct SteamAchievement: Identifiable, Decodable {
    var id: String { apiname }
    let apiname: String
    let achieved: Int
    let unlocktime: Int?
    let name: String?
    let description: String?
    // Joined in from GetGlobalAchievementPercentagesForApp after fetch (not part
    // of the GetPlayerAchievements response, so it's a mutable overlay).
    var globalPercent: Double? = nil
    // Joined in from fetchAchievementIcons after fetch — see that function for why
    // this can't come from the relay/client-protocol schema.
    var iconURL: String? = nil

    private enum CodingKeys: String, CodingKey {
        case apiname, achieved, unlocktime, name, description
    }

    var rarityLabel: String? {
        guard let p = globalPercent else { return nil }
        if p < 5 { return "Ultra Rare" }
        if p < 15 { return "Rare" }
        return nil
    }

    // Inferred, not tracked (no persisted "last seen" store) — good enough to
    // flag "you just unlocked this in-game" when tabbing back into Mist.
    var isRecentlyUnlocked: Bool {
        guard achieved == 1, let t = unlocktime, t > 0 else { return false }
        return Date().timeIntervalSince1970 - Double(t) < 600
    }
}

struct SteamAppDetails: Decodable {
    struct Genre: Decodable { let description: String }
    struct Screenshot: Decodable { let id: Int; let path_full: String? }
    struct Release: Decodable { let date: String? }
    let short_description: String?
    let genres: [Genre]?
    let developers: [String]?
    let publishers: [String]?
    let screenshots: [Screenshot]?
    let release_date: Release?

    var genreNames: [String] { (genres ?? []).map(\.description) }
    var developerName: String? { developers?.first ?? publishers?.first }
    // Steam returns "8 Jun, 2021" etc.; pull a year if present.
    var releaseYear: String? {
        guard let d = release_date?.date else { return nil }
        if let m = d.range(of: #"\d{4}"#, options: .regularExpression) { return String(d[m]) }
        return nil
    }
    var screenshotURLs: [String] { (screenshots ?? []).compactMap(\.path_full) }
}

struct FeaturedCategoriesResponse: Decodable {
    let specials: FeaturedCategory?
    let top_sellers: FeaturedCategory?
    let new_releases: FeaturedCategory?
    let coming_soon: FeaturedCategory?
}

struct FeaturedCategory: Decodable {
    let id: String
    let name: String
    let items: [FeaturedItem]
}

struct FeaturedItem: Identifiable, Decodable {
    let id: Int
    let name: String
    let large_capsule_image: String?
    let small_capsule_image: String?
    let discounted: Bool?
    let discount_percent: Int?
    let final_price: Int?

    var appid: String { String(id) }
    var imageURL: String? { large_capsule_image ?? small_capsule_image }
    var priceLabel: String {
        guard let final = final_price else { return "View on Steam" }
        let dollars = Double(final) / 100
        if discounted == true, let pct = discount_percent, pct > 0 {
            return String(format: "-%d%% · $%.2f", pct, dollars)
        }
        return String(format: "$%.2f", dollars)
    }
}

// One result from the public storesearch API — the wider Steam catalog, not
// filtered to what the signed-in account owns.
struct StoreSearchResult: Identifiable, Decodable {
    let id: Int
    let name: String
    let tiny_image: String?
    struct Price: Decodable { let final_formatted: String? }
    let price: Price?
    var appid: String { String(id) }
    // The search API only includes `price` for some listings even when the game
    // isn't free, so an absent price means "unknown," not "free" — don't guess.
    var priceLabel: String { price?.final_formatted ?? "View on Steam" }
}

// One Epic Games Store weekly free promotion. Mist can't run Epic's checkout
// flow (that needs an authenticated purchase-flow call we don't reverse-
// engineer — see claimURL), so this is a discovery surface: what's free right
// now / coming up, with a direct link to actually claim it on epicgames.com.
struct EpicFreeGame: Identifiable {
    let id: String
    let title: String
    let imageURL: String?
    let pageSlug: String?
    let endDate: Date?
    let isCurrentlyFree: Bool

    var claimURL: URL? {
        guard let pageSlug else { return URL(string: "https://store.epicgames.com/en-US/free-games") }
        return URL(string: "https://store.epicgames.com/en-US/p/\(pageSlug)")
    }
}

enum EpicPromotionsService {
    // Public, keyless endpoint — the same one store.epicgames.com's own free-games
    // shelf calls. No Epic login needed to see what's free.
    static func fetchFreeGames() async -> [EpicFreeGame] {
        guard let url = URL(string: "https://store-site-backend-static.ak.epicgames.com/freeGamesPromotions?locale=en-US&country=US&allowCountries=US"),
              let (data, response) = try? await URLSession.shared.data(from: url),
              let http = response as? HTTPURLResponse, http.statusCode == 200 else { return [] }

        struct Resp: Decodable {
            struct DataWrap: Decodable { let Catalog: Catalog }
            struct Catalog: Decodable { let searchStore: SearchStore }
            struct SearchStore: Decodable { let elements: [Element] }
            struct Element: Decodable {
                let title: String
                let id: String
                let keyImages: [KeyImage]?
                let offerMappings: [Mapping]?
                let promotions: Promotions?
            }
            struct KeyImage: Decodable { let type: String; let url: String }
            struct Mapping: Decodable { let pageSlug: String }
            struct Promotions: Decodable {
                let promotionalOffers: [OfferWindow]?
                let upcomingPromotionalOffers: [OfferWindow]?
            }
            struct OfferWindow: Decodable { let promotionalOffers: [Offer] }
            struct Offer: Decodable { let endDate: String }
            let data: DataWrap
        }
        guard let decoded = try? JSONDecoder().decode(Resp.self, from: data) else { return [] }

        let iso = ISO8601DateFormatter()
        return decoded.data.Catalog.searchStore.elements.compactMap { el -> EpicFreeGame? in
            let active = el.promotions?.promotionalOffers?.first?.promotionalOffers.first
            let upcoming = el.promotions?.upcomingPromotionalOffers?.first?.promotionalOffers.first
            guard let window = active ?? upcoming else { return nil }
            let image = el.keyImages?.first(where: { $0.type == "OfferImageWide" || $0.type == "Thumbnail" })?.url
            return EpicFreeGame(
                id: el.id, title: el.title, imageURL: image,
                pageSlug: el.offerMappings?.first?.pageSlug,
                endDate: iso.date(from: window.endDate),
                isCurrentlyFree: active != nil
            )
        }
    }
}

struct WorkshopBrowseItem: Identifiable, Decodable {
    var id: String { publishedfileid }
    let publishedfileid: String
    let result: Int
    let title: String?
    let short_description: String?
    let preview_url: String?
    let file_size: String?   // bytes, as a string
    let time_updated: Int?
    let subscriptions: Int?
    let favorited: Int?

    var sizeFormatted: String? {
        guard let s = file_size, let bytes = Int64(s), bytes > 0 else { return nil }
        if bytes > 1_073_741_824 { return "\(bytes / 1_073_741_824) GB" }
        if bytes > 1_048_576 { return "\(bytes / 1_048_576) MB" }
        return "\(bytes / 1024) KB"
    }
}

// MARK: - Achievement Relay (client protocol via Mist's single login)

// Bridges to the bundled AchievementRelay helper (a self-contained SteamKit2 tool,
// like DepotDownloader) which speaks Steam's client protocol using Mist's single
// QR-login session — reading achievement state and (when a game unlocks one)
// writing it to the real profile, with no Steam Web API key and no Steam client.
enum RelayManager {
    static var binaryPath: URL { MistEnv.toolsDir.appendingPathComponent("AchievementRelay") }
    static var sessionPath: URL { MistEnv.supportDir.appendingPathComponent("steam_session.json") }
    static var isInstalled: Bool { FileManager.default.isExecutableFile(atPath: binaryPath.path) }

    // Runs the relay off the main thread and returns its stdout (JSON). The read
    // happens on a background queue so the pipe never deadlocks and the UI never
    // blocks on the ~seconds-long Steam round-trip.
    private static func run(_ args: [String]) async throws -> Data {
        guard isInstalled else { throw SteamAuthError(message: "The achievements helper isn't installed yet.") }
        guard FileManager.default.fileExists(atPath: sessionPath.path) else {
            throw SteamAuthError(message: "Sign in to Steam first to load achievements.")
        }
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global().async {
                let p = Process()
                p.executableURL = binaryPath
                p.arguments = [sessionPath.path] + args
                let out = Pipe()
                p.standardOutput = out
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(throwing: error); return }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus == 0 {
                    cont.resume(returning: data)
                } else {
                    cont.resume(throwing: SteamAuthError(message: "This game has no achievements, or they couldn't be loaded."))
                }
            }
        }
    }

    static func achievements(appid: String) async throws -> [SteamAchievement] {
        let data = try await run([appid])
        return try JSONDecoder().decode([SteamAchievement].self, from: data)
    }

    // Push one achievement to the real Steam profile. Returns true when it's
    // confirmed present afterward — either freshly stored (ok) OR already earned
    // (alreadyUnlocked), since "already on your profile" is a success, not a
    // failure, for our sync-what-you-earned flow.
    @discardableResult
    static func unlock(appid: String, apiname: String) async throws -> Bool {
        let data = try await run([appid, "--unlock", apiname])
        struct R: Decodable { let ok: Bool?; let alreadyUnlocked: Bool? }
        let r = try? JSONDecoder().decode(R.self, from: data)
        return (r?.ok ?? false) || (r?.alreadyUnlocked ?? false)
    }

    // The achievement schema in gbe_fork's steam_settings/achievements.json format.
    static func gbeSchema(appid: String) async throws -> Data {
        try await run([appid, "--schema"])
    }

    // Steam Family library sharing: appids another family member owns that this
    // account can currently install/play, over the same client-protocol session
    // (no separate family-management login). Empty array if not in a family.
    static func familyLibrary() async throws -> [FamilySharedGame] {
        let data = try await run(["--family"])
        return try JSONDecoder().decode([FamilySharedGame].self, from: data)
    }

    // The account's own owned games over the same client-protocol session — used
    // instead of the Steam Web API's GetOwnedGames (which needs a separately-minted
    // web token Mist's one-QR flow doesn't reliably have). Empty on any failure.
    static func ownedLibrary() async throws -> [RelayOwnedGame] {
        let data = try await run(["--owned"])
        return try JSONDecoder().decode([RelayOwnedGame].self, from: data)
    }

    // Persona name + avatar for the sidebar footer — over the same
    // client-protocol session as everything else, so a real avatar doesn't
    // need a separately-obtained Steam Web API key (which the one-QR-login
    // design deliberately avoids everywhere else too).
    static func persona() async throws -> RelayPersona {
        let data = try await run(["--persona"])
        return try JSONDecoder().decode(RelayPersona.self, from: data)
    }

    // Steam Cloud: read-only for now. Upload (writing new saves back to the
    // cloud) is implemented in the relay and protocol-correct — verified
    // against a real Steam client's own captured traffic — but every upload
    // attempt gets issued a CDN URL whose signature never validates, for
    // reasons that trace to Steam's backend rather than anything client-side
    // (confirmed the same failure against the exact bucket a real client
    // uploaded to successfully). Not wired into the UI until that's resolved.
    static func cloudQuota(appid: String) async throws -> CloudQuota {
        let data = try await run(["--cloud-quota", appid])
        return try JSONDecoder().decode(CloudQuota.self, from: data)
    }

    static func cloudFiles(appid: String) async throws -> [CloudFile] {
        let data = try await run(["--cloud-list", appid])
        return try JSONDecoder().decode([CloudFile].self, from: data)
    }

    // Downloads one cloud file to `localPath`, overwriting it. Returns the
    // byte count actually written.
    @discardableResult
    static func cloudDownload(appid: String, path: String, localPath: URL) async throws -> Int {
        let data = try await run(["--cloud-download", appid, path, localPath.path])
        struct R: Decodable { let bytes: Int }
        let r = try JSONDecoder().decode(R.self, from: data)
        return r.bytes
    }
}

struct CloudQuota: Decodable {
    let existingFiles: Int
    let existingBytes: Int
    let maxNumFiles: Int
    let maxNumBytes: Int
}

// `path` is the fully path-prefixed name (e.g. "cfg/config.cfg") Cloud's
// download/upload/delete RPCs actually need — `fileName` is just the bare
// display name a user would recognize.
struct CloudFile: Decodable, Identifiable {
    let fileName: String
    let path: String
    let sha: String
    let timeStamp: Int
    let rawFileSize: Int
    let persistState: Int
    var id: String { path }
}

struct RelayPersona: Decodable {
    let personaName: String
    let avatarHash: String
    // Steam's own CDN URL shape for avatar images — stable, unauthenticated,
    // the same one steamcommunity.com itself serves avatars from.
    var avatarURL: URL? {
        guard !avatarHash.isEmpty else { return nil }
        return URL(string: "https://avatars.steamstatic.com/\(avatarHash)_full.jpg")
    }
}

struct FamilySharedGame: Decodable {
    let appid: Int
    let name: String
    let ownerSteamID: UInt64
    var id: String { String(appid) }
}

struct RelayOwnedGame: Decodable {
    let appid: Int
    let name: String
    var playtimeForever: Int = 0   // minutes
    var lastPlayed: Int = 0        // unix seconds, 0 if never
    var id: String { String(appid) }
}

// MARK: - GBE (Steamworks emulator) — in-game achievements + overlay

// Deploys gbe_fork's steam_api64.dll/steamclient64.dll/overlay into a game so it
// runs under Wine thinking Steam is present — recording achievement unlocks (and
// showing the overlay) with no Steam client. Unlocks land in a local gse_save/
// folder next to the exe; after the game exits, syncAchievements() pushes any new
// Deploys DXVK-macOS (a MoltenVK-tuned DXVK) into the Wine prefix so D3D10/11
// games render on Mist's OWN engine — no CrossOver or Game Porting Toolkit
// needed. Stock upstream DXVK can't do this on Apple Silicon (it needs Vulkan
// 1.3 + geometry/tessellation shaders the GPU lacks); this build targets Vulkan
// 1.1 and relaxes those. Verified to bring up a native "Apple M2" D3D11 device.
// D3D12-only titles still need the D3DMetal path (D3DMetalProvider); D3D12 games
// with a D3D11 fallback (most Unity) auto-select DXVK here and work.
enum DXVKManager {
    static var dllDir: URL { MistEnv.toolsDir.appendingPathComponent("dxvk") }
    static var isBundled: Bool {
        FileManager.default.fileExists(atPath: dllDir.appendingPathComponent("d3d11.dll").path)
    }

    // The DXVK-macOS DLLs to drop over wine's builtins. dxgi stays builtin — this
    // build pairs with wine's dxgi rather than shipping its own.
    private static let dlls = ["d3d11.dll", "d3d10core.dll"]

    // WINEDLLOVERRIDES value: DXVK d3d11/d3d10core as native, everything else
    // (dxgi, d3d12, d3d9) left to wine's builtins. Only meaningful once deploy()
    // has copied the DLLs into system32.
    static let overrides = "d3d11,d3d10core=n;dxgi,d3d9,d3d12,d3d12core=b"

    // Copy the DLLs into the prefix's system32 (idempotent — skips if the bundled
    // and installed files already match by size). Safe to call before every launch.
    static func deployIfNeeded() {
        guard isBundled else { return }
        let fm = FileManager.default
        let sys32 = MistEnv.winePrefix.appendingPathComponent("drive_c/windows/system32")
        guard fm.fileExists(atPath: sys32.path) else { return }
        for name in dlls {
            let src = dllDir.appendingPathComponent(name)
            let dst = sys32.appendingPathComponent(name)
            let srcSize = (try? fm.attributesOfItem(atPath: src.path)[.size] as? Int) ?? nil
            let dstSize = (try? fm.attributesOfItem(atPath: dst.path)[.size] as? Int) ?? nil
            if srcSize != nil, srcSize == dstSize { continue }  // already deployed
            try? fm.removeItem(at: dst)
            try? fm.copyItem(at: src, to: dst)
        }
    }
}

// ones to the real Steam profile via RelayManager. This is the emulator half of
// the in-game achievements feature; the relay is the "make it real" half.
enum GBEManager {
    static var dllDir: URL { MistEnv.toolsDir.appendingPathComponent("gbe") }
    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: dllDir.appendingPathComponent("steam_api64.dll").path)
    }

    // Portable save dir gbe_fork writes unlocks into (set via local_save_path),
    // relative to the game's steam_api64.dll. Kept local so Mist can read it back.
    static let saveDirName = "gse_save"

    // Swap gbe_fork's DLLs into the game dir + write steam_settings. Idempotent:
    // the game's original steam_api64.dll is backed up once to .mist-orig so the
    // swap can be reverted, and re-deploying just refreshes the emu files.
    static func deploy(gameDir: String, appid: String) throws {
        guard isInstalled else { throw SteamAuthError(message: "The achievements emulator isn't installed yet.") }
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: gameDir)

        // steam_api64.dll sits wherever the game keeps it — find it (some games
        // nest it under a data subfolder). Deploy beside each one we find.
        let apiDLLs = locateSteamAPIDLLs(in: dir)
        let targets = apiDLLs.isEmpty ? [dir.appendingPathComponent("steam_api64.dll")] : apiDLLs
        for target in targets {
            let folder = target.deletingLastPathComponent()
            // Back up the original once.
            let backup = target.appendingPathExtension("mist-orig")
            if fm.fileExists(atPath: target.path), !fm.fileExists(atPath: backup.path) {
                try? fm.moveItem(at: target, to: backup)
            }
            try? fm.removeItem(at: target)
            try fm.copyItem(at: dllDir.appendingPathComponent("steam_api64.dll"), to: target)
            for extra in ["steamclient64.dll", "GameOverlayRenderer64.dll"] {
                let dst = folder.appendingPathComponent(extra)
                try? fm.removeItem(at: dst)
                try? fm.copyItem(at: dllDir.appendingPathComponent(extra), to: dst)
            }
            try writeSteamSettings(in: folder, appid: appid)
        }
    }

    private static func writeSteamSettings(in folder: URL, appid: String) throws {
        let fm = FileManager.default
        let settings = folder.appendingPathComponent("steam_settings")
        try fm.createDirectory(at: settings, withIntermediateDirectories: true)
        try appid.write(to: settings.appendingPathComponent("steam_appid.txt"), atomically: true, encoding: .utf8)
        // Portable local saves so unlocks land in <folder>/gse_save/ for the sync.
        let userIni = "[user::saves]\nlocal_save_path=./\(saveDirName)\n"
        try userIni.write(to: settings.appendingPathComponent("configs.user.ini"), atomically: true, encoding: .utf8)
    }

    // Fetch the game's achievement schema and write it into every steam_settings
    // folder as achievements.json. CRITICAL: gbe_fork silently ignores any
    // SetAchievement() call for an achievement not in this schema, so without it
    // nothing is ever recorded. Fetched over the client protocol (Mist's login) —
    // best-effort: a game with no achievements, or a transient Steam hiccup, just
    // means no schema (the game still runs fine).
    static func installSchema(gameDir: String, appid: String) async {
        guard let data = try? await RelayManager.gbeSchema(appid: appid), data.count > 2 else { return }
        for folder in steamSettingsFolders(in: gameDir) {
            try? data.write(to: folder.appendingPathComponent("achievements.json"))
        }
    }

    // Synchronous scan (kept out of async context — DirectoryEnumerator iteration
    // isn't async-safe) for every steam_settings folder deploy created.
    private static func steamSettingsFolders(in gameDir: String) -> [URL] {
        let fm = FileManager.default
        guard let en = fm.enumerator(at: URL(fileURLWithPath: gameDir), includingPropertiesForKeys: nil) else { return [] }
        var out: [URL] = []
        for case let url as URL in en where url.lastPathComponent == "steam_settings" { out.append(url) }
        return out
    }

    // Find the game's steam_api64.dll(s), skipping ones we already replaced.
    private static func locateSteamAPIDLLs(in root: URL) -> [URL] {
        var found: [URL] = []
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return found }
        for case let url as URL in en where url.lastPathComponent == "steam_api64.dll" {
            found.append(url)
        }
        return found
    }

    // API names of achievements gbe_fork recorded as unlocked during play. It
    // writes them under <dll folder>/gse_save/<appid>/achievements.json; we scan
    // for any such file (the dll can be nested) and read the earned entries.
    // Parser is deliberately lenient about gbe_fork's exact on-disk shape.
    static func locallyUnlocked(gameDir: String, appid: String) -> [String] {
        let fm = FileManager.default
        var result: Set<String> = []
        guard let en = fm.enumerator(at: URL(fileURLWithPath: gameDir), includingPropertiesForKeys: nil) else { return [] }
        for case let url as URL in en where url.lastPathComponent == "achievements.json"
            && url.deletingLastPathComponent().pathComponents.contains(saveDirName) {
            guard let data = try? Data(contentsOf: url),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            for (name, val) in obj {
                if let d = val as? [String: Any] {
                    let earned = (d["earned"] as? Bool) ?? ((d["earned"] as? Int) == 1)
                        || ((d["Achieved"] as? Int) == 1) || ((d["achieved"] as? Int) == 1)
                    if earned { result.insert(name) }
                }
            }
        }
        return Array(result)
    }
}

// MARK: - Steam Game Downloads (DepotDownloader — native, no Wine needed to download)
//
// DepotDownloader (SteamRE, MIT) talks Steam's real depot protocol directly, so games
// can be downloaded without ever running Steam's own client under Wine. It manages its
// own Steam session (a deeper CM connection than SteamAuthManager's lightweight Web API
// calls), so the first download may prompt its own QR scan; the session is then cached
// on disk for subsequent installs.

// Mist downloads and manages DepotDownloader itself — no Homebrew, no external
// package manager. This also sidesteps Gatekeeper: Homebrew's cask installer applies
// com.apple.quarantine to DepotDownloader (it's only ad-hoc signed, so quarantined
// binaries get blocked until the user manually approves them in System Settings).
// A file Mist downloads and extracts itself (via URLSession + /usr/bin/unzip, the
// same pattern already used for the Wine engine) never gets that attribute set, so
// it just runs.
enum DepotDownloaderManager {
    static let version = "3.4.0"
    #if arch(arm64)
    static let downloadURL = URL(string:
        "https://github.com/SteamRE/DepotDownloader/releases/download/DepotDownloader_3.4.0/DepotDownloader-macos-arm64.zip")!
    static let sha256 = "60e80c7c496f3f9a079cd3c62036b35d088c27bc0149baf38f009eb57a52f6a5"
    #else
    static let downloadURL = URL(string:
        "https://github.com/SteamRE/DepotDownloader/releases/download/DepotDownloader_3.4.0/DepotDownloader-macos-x64.zip")!
    static let sha256 = "3214b689564d73e9342a8a4aef693de6ad3d293801b0f300a4466f60ec75befb"
    #endif

    static var installPath: URL {
        MistEnv.toolsDir.appendingPathComponent("DepotDownloader")
    }

    static var isInstalled: Bool {
        FileManager.default.isExecutableFile(atPath: installPath.path)
    }

    // Downloads, verifies, and extracts DepotDownloader into Mist's own support
    // directory. Safe to call repeatedly — no-ops once installed.
    static func ensureInstalled(progress: @escaping (String) -> Void) async throws {
        guard !isInstalled else { return }

        progress("Downloading DepotDownloader…")
        let (tmpFile, response) = try await URLSession.shared.download(from: downloadURL)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw SteamAuthError(message: "Failed to download DepotDownloader (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)).")
        }
        let fm = FileManager.default
        // download(from:)'s temp file is removed as soon as this function returns
        // control to the caller once, so move it somewhere stable before awaiting again.
        let zipPath = fm.temporaryDirectory.appendingPathComponent("depotdownloader-\(UUID().uuidString).zip")
        try fm.moveItem(at: tmpFile, to: zipPath)
        defer { try? fm.removeItem(at: zipPath) }

        progress("Verifying checksum…")
        guard try sha256Hex(of: zipPath) == sha256 else {
            throw SteamAuthError(message: "DepotDownloader download failed checksum verification. Try again.")
        }

        progress("Installing DepotDownloader…")
        let extractDir = fm.temporaryDirectory.appendingPathComponent("depotdownloader-extract-\(UUID().uuidString)")
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: extractDir) }
        guard MistEnv.run(URL(fileURLWithPath: "/usr/bin/unzip"), ["-o", zipPath.path, "-d", extractDir.path]) == 0 else {
            throw SteamAuthError(message: "Failed to extract the DepotDownloader archive.")
        }
        let extractedBinary = extractDir.appendingPathComponent("DepotDownloader")
        guard fm.fileExists(atPath: extractedBinary.path) else {
            throw SteamAuthError(message: "Unexpected DepotDownloader archive layout.")
        }

        try fm.createDirectory(at: installPath.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: installPath.path) { try fm.removeItem(at: installPath) }
        try fm.moveItem(at: extractedBinary, to: installPath)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installPath.path)
    }

    private static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let data = handle.readData(ofLength: 8 * 1024 * 1024)
            if data.isEmpty { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

private struct MistInstalledGame: Codable {
    let appid: String
    let name: String
    let installDir: String
    let sizeBytes: Int64
}

// Windows (and therefore Wine) silently strip trailing dots and spaces from every
// path component. A game whose Steam title ends in one — e.g. "Easy Delivery Co."
// — installs into a folder Wine then can't address, so launching fails with
// "could not open working directory". Trim those trailing chars (and replace "/")
// so the on-disk folder name is Wine-safe.
func wineSafeDirName(_ name: String) -> String {
    var s = name.replacingOccurrences(of: "/", with: "-")
    while let c = s.last, c == "." || c == " " { s.removeLast() }
    return s.isEmpty ? "game" : s
}

// DepotDownloader doesn't write Steam-format appmanifest_*.acf files, so Mist tracks
// what it has installed itself in a small JSON file alongside the real Steam manifests.
enum MistManifest {
    static func fileURL(steamAppsDir: URL) -> URL {
        steamAppsDir.appendingPathComponent("mist_manifest.json")
    }

    fileprivate static func load(steamAppsDir: URL) -> [MistInstalledGame] {
        guard let data = try? Data(contentsOf: fileURL(steamAppsDir: steamAppsDir)),
              let list = try? JSONDecoder().decode([MistInstalledGame].self, from: data) else { return [] }
        return list
    }

    fileprivate static func add(_ game: MistInstalledGame, steamAppsDir: URL) {
        var list = load(steamAppsDir: steamAppsDir)
        list.removeAll { $0.appid == game.appid }
        list.append(game)
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? FileManager.default.createDirectory(at: steamAppsDir, withIntermediateDirectories: true)
        try? data.write(to: fileURL(steamAppsDir: steamAppsDir))
    }

    // Games Mist installed itself, in Game model form for merging into the library.
    // Also migrates any legacy install folder with a Wine-unsafe name (trailing
    // dot/space) by renaming it in place and rewriting the manifest — so games
    // installed before wineSafeDirName existed become launchable.
    static func installedGames(steamAppsDir: URL) -> [Game] {
        let fm = FileManager.default
        var list = load(steamAppsDir: steamAppsDir)
        var changed = false
        for i in list.indices {
            let url = URL(fileURLWithPath: list[i].installDir)
            let safe = wineSafeDirName(url.lastPathComponent)
            guard safe != url.lastPathComponent else { continue }
            let newURL = url.deletingLastPathComponent().appendingPathComponent(safe)
            if fm.fileExists(atPath: url.path), !fm.fileExists(atPath: newURL.path) {
                try? fm.moveItem(at: url, to: newURL)
            }
            list[i] = MistInstalledGame(appid: list[i].appid, name: list[i].name,
                                        installDir: newURL.path, sizeBytes: list[i].sizeBytes)
            changed = true
        }
        if changed, let data = try? JSONEncoder().encode(list) {
            try? data.write(to: fileURL(steamAppsDir: steamAppsDir))
        }
        return list.map {
            Game(id: $0.appid, name: $0.name, source: .steam, installDir: $0.installDir,
                sizeBytes: $0.sizeBytes, isInstalled: fm.fileExists(atPath: $0.installDir),
                imageURL: SteamLibraryService.coverURL(forAppID: $0.appid))
        }
    }

    static func remove(appid: String, steamAppsDir: URL) {
        var list = load(steamAppsDir: steamAppsDir)
        list.removeAll { $0.appid == appid }
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: fileURL(steamAppsDir: steamAppsDir))
    }
}

// A .exe the user pointed Mist at directly — software Mist didn't install and
// doesn't own. exePath is a real macOS path (never copied into the Wine prefix;
// Wine addresses host paths directly, so nothing gets duplicated).
struct CustomApp: Codable, Identifiable, Equatable {
    let id: String          // UUID string, stable across renames/moves
    var name: String
    var exePath: String
    var addedAt: Double     // unix seconds
    var lastPlayed: Double = 0
}

// Separate from MistManifest (which is Steam/depot-specific) since custom apps
// aren't tied to a Steam appid or any store at all.
enum CustomAppsManifest {
    static func fileURL(supportDir: URL) -> URL {
        supportDir.appendingPathComponent("custom_apps.json")
    }

    static func load(supportDir: URL) -> [CustomApp] {
        guard let data = try? Data(contentsOf: fileURL(supportDir: supportDir)),
              let list = try? JSONDecoder().decode([CustomApp].self, from: data) else { return [] }
        return list
    }

    private static func save(_ list: [CustomApp], supportDir: URL) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        try? data.write(to: fileURL(supportDir: supportDir))
    }

    // Adding the same exe path twice updates the existing entry (keeps its id,
    // playtime, etc.) instead of creating a duplicate — the user re-picking a file
    // they already added shouldn't split it into two cards.
    @discardableResult
    static func add(name: String, exePath: String, supportDir: URL) -> [CustomApp] {
        var list = load(supportDir: supportDir)
        if let idx = list.firstIndex(where: { $0.exePath == exePath }) {
            list[idx].name = name
        } else {
            list.append(CustomApp(id: UUID().uuidString, name: name, exePath: exePath,
                                  addedAt: Date().timeIntervalSince1970))
        }
        save(list, supportDir: supportDir)
        return list
    }

    @discardableResult
    static func remove(id: String, supportDir: URL) -> [CustomApp] {
        var list = load(supportDir: supportDir)
        list.removeAll { $0.id == id }
        save(list, supportDir: supportDir)
        return list
    }

    // Re-point an entry at a new file location after the original moved/was
    // deleted ("Locate…" in the UI) — keeps the same id and history.
    @discardableResult
    static func relocate(id: String, newExePath: String, supportDir: URL) -> [CustomApp] {
        var list = load(supportDir: supportDir)
        if let idx = list.firstIndex(where: { $0.id == id }) { list[idx].exePath = newExePath }
        save(list, supportDir: supportDir)
        return list
    }

    static func recordLastPlayed(id: String, supportDir: URL) {
        var list = load(supportDir: supportDir)
        if let idx = list.firstIndex(where: { $0.id == id }) { list[idx].lastPlayed = Date().timeIntervalSince1970 }
        save(list, supportDir: supportDir)
    }

    static func asGames(supportDir: URL) -> [Game] {
        let fm = FileManager.default
        return load(supportDir: supportDir).map { app in
            let exists = fm.fileExists(atPath: app.exePath)
            return Game(id: app.id, name: app.name, source: .custom,
                       installDir: URL(fileURLWithPath: app.exePath).deletingLastPathComponent().path,
                       sizeBytes: 0, isInstalled: exists,
                       lastPlayed: app.lastPlayed > 0 ? Date(timeIntervalSince1970: app.lastPlayed) : nil,
                       addedAt: Date(timeIntervalSince1970: app.addedAt),
                       customExePath: app.exePath)
        }
    }
}

struct WorkshopItem: Identifiable {
    let id: String  // pubfile ID (the folder name DepotDownloader creates)
    let sizeBytes: Int64

    var sizeFormatted: String {
        if sizeBytes > 1_073_741_824 {
            return "\(sizeBytes / 1_073_741_824) GB"
        } else if sizeBytes > 1_048_576 {
            return "\(sizeBytes / 1_048_576) MB"
        } else if sizeBytes > 0 {
            return "\(sizeBytes / 1024) KB"
        }
        return "—"
    }
}

// Workshop items are tracked purely by scanning steamapps/workshop/content/<appid>/
// (Steam's own layout — see DownloadManager.installWorkshopItem) rather than a
// separate manifest, since the folder itself is the source of truth.
enum MistWorkshop {
    static func installedItems(appid: String, steamAppsDir: URL) -> [WorkshopItem] {
        let dir = steamAppsDir.appendingPathComponent("workshop/content/\(appid)")
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil) else { return [] }
        return entries
            .map { WorkshopItem(id: $0.lastPathComponent, sizeBytes: directorySize($0)) }
            .sorted { $0.id < $1.id }
    }

    private static func directorySize(_ url: URL) -> Int64 {
        guard let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in en {
            total += Int64((try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }
}

// Per-game preferences (currently just custom launch arguments), keyed by
// Game.id (appid for Steam, app_name for Epic). Separate from MistManifest
// since it applies to every game, not just ones Mist itself installed.
private struct GameLaunchSettings: Codable {
    var customArgs: String = ""
}

enum GameSettingsStore {
    private static var fileURL: URL {
        MistEnv.supportDir.appendingPathComponent("game_settings.json")
    }

    private static func load() -> [String: GameLaunchSettings] {
        guard let data = try? Data(contentsOf: fileURL),
              let dict = try? JSONDecoder().decode([String: GameLaunchSettings].self, from: data) else { return [:] }
        return dict
    }

    private static func save(_ dict: [String: GameLaunchSettings]) {
        guard let data = try? JSONEncoder().encode(dict) else { return }
        try? FileManager.default.createDirectory(at: MistEnv.supportDir, withIntermediateDirectories: true)
        try? data.write(to: fileURL)
    }

    static func customArgs(for gameID: String) -> String {
        load()[gameID]?.customArgs ?? ""
    }

    static func setCustomArgs(_ args: String, for gameID: String) {
        var dict = load()
        var entry = dict[gameID] ?? GameLaunchSettings()
        entry.customArgs = args
        dict[gameID] = entry
        save(dict)
    }

    // Naive shell-style tokenizer: splits on whitespace, honoring double quotes
    // for args containing spaces (e.g. custom paths). Good enough for the
    // simple flag-style arguments games typically take.
    static func tokenize(_ args: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        for char in args {
            if char == "\"" {
                inQuotes.toggle()
            } else if char.isWhitespace && !inQuotes {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else {
                current.append(char)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }
}

enum DownloadState: Equatable {
    case queued
    case downloading
    case paused
    case failed(String)
    case done
}

struct InstallSize: Codable, Equatable {
    var total: Int64
    var parts: [String: Int64] = [:]
}

enum InstallLocation {
    private static let key = "installLocation"

    static var custom: URL? {
        get { UserDefaults.standard.string(forKey: key).map { URL(fileURLWithPath: $0) } }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue.path, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    static func builtIn(for source: GameSource) -> URL {
        switch source {
        case .epic:
            return MistEnv.supportDir.appendingPathComponent("drive_c/Epic Games")
        case .steam, .custom:
            return MistEnv.supportDir.appendingPathComponent("drive_c/Program Files (x86)/Steam/steamapps/common")
        }
    }

    static func folder(for source: GameSource) -> URL {
        custom ?? builtIn(for: source)
    }

    static func availableBytes(at url: URL) -> Int64? {
        guard let existing = nearestExisting(url),
              let values = try? existing.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let bytes = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return bytes
    }

    static func isWritable(_ url: URL) -> Bool {
        guard let existing = nearestExisting(url) else { return false }
        return FileManager.default.isWritableFile(atPath: existing.path)
    }

    private static func nearestExisting(_ url: URL) -> URL? {
        var candidate = url
        while !FileManager.default.fileExists(atPath: candidate.path) {
            let parent = candidate.deletingLastPathComponent()
            if parent.path == candidate.path { return nil }
            candidate = parent
        }
        return candidate
    }
}

// A single entry in the download queue — a Steam app or one of its Workshop
// items. `id` disambiguates the two: a plain appid for the base game, or
// "appid:pubfileID" for a workshop item, so a game and its own workshop
// content can queue independently without colliding.
struct DownloadQueueItem: Identifiable, Equatable {
    let id: String
    let appid: String
    var name: String
    let pubfileID: String?
    let coverURL: URL?
    var source: GameSource = .steam
    var folder: String = ""
    var cleanupPath: String? = nil
    var size: InstallSize? = nil
    var state: DownloadState = .queued
    var progress: Double? = nil
    var statusText: String = ""
    var bytesPerSecond: Double? = nil
    var etaSeconds: Double? = nil

    var downloadedBytes: Int64? {
        guard let total = size?.total, total > 0, let progress else { return nil }
        return Int64(Double(total) * progress)
    }

    var speedFormatted: String? {
        guard let bps = bytesPerSecond, bps > 1024 else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(bps), countStyle: .file) + "/s"
    }

    var etaFormatted: String? {
        guard let s = etaSeconds, s.isFinite, s > 0 else { return nil }
        let mins = Int(s) / 60
        if mins < 1 { return "< 1 min left" }
        if mins < 60 { return "\(mins) min left" }
        return "\(mins / 60)h \(mins % 60)m left"
    }
}

private struct StoredDownload: Codable {
    let id: String
    let appid: String
    let name: String
    let pubfileID: String?
    let coverURL: URL?
    let source: GameSource
    let folder: String
    let cleanupPath: String?
    let size: InstallSize?
    let progress: Double?
    let paused: Bool
    let failure: String?
}

private final class LineBuffer {
    private var pending = Data()

    func lines(from data: Data) -> [String] {
        pending.append(data)
        var out: [String] = []
        while let index = pending.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let lineData = pending[pending.startIndex..<index]
            pending.removeSubrange(pending.startIndex...index)
            if let line = String(data: lineData, encoding: .utf8)?.trimmingCharacters(in: .whitespaces), !line.isEmpty {
                out.append(line)
            }
        }
        return out
    }
}

private struct DepotTracker {
    var sizes: [String: Int64]
    var current: String?
    var finished: Set<String> = []

    private var total: Int64 { sizes.values.reduce(0, +) }

    func overall(_ percent: Double) -> Double {
        let fraction = min(1, max(0, percent / 100))
        guard total > 0, let current, let currentSize = sizes[current] else { return fraction }
        let done = finished.subtracting([current]).reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) }
        return min(1, (Double(done) + Double(currentSize) * fraction) / Double(total))
    }

    var finishedFraction: Double? {
        guard total > 0 else { return nil }
        let done = finished.reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) }
        return min(1, Double(done) / Double(total))
    }
}

final class DownloadManager: ObservableObject {
    @Published var queue: [DownloadQueueItem] = []
    var onFinished: ((DownloadQueueItem, @escaping () -> Void) -> Void)?

    private var process: Process?
    private var runningID: String?
    private var activeID: String?
    private var attempt = 0
    private let steamAppsDir: URL

    // downloadStatusText only ever shows the latest line, which is useless for
    // diagnosing a failure (the real error scrolls past before anyone can read it).
    // Keep the last several lines so a failure message can actually explain itself.
    private var recentOutputLines: [String] = []
    private let maxRecentLines = 12

    // Steam's CM (client protocol) servers occasionally fail a connection attempt
    // outright rather than just being slow — a well-documented flaky pattern (see
    // SteamRE/DepotDownloader issues #540, #543) unrelated to local network health.
    // A bounded auto-retry papers over this instead of failing the whole install on
    // what's usually a one-off hiccup.
    private var connectionRetryCount = 0
    private let maxConnectionRetries = 2
    private static let connectionFailureMarkers = [
        "TryAnotherCM", "InitializeSteam failed", "AsyncJobFailedException",
        "Unable to get steam3 credentials", "Timeout connecting to Steam3",
    ]

    // Set right before intentionally terminating a process (pause/cancel) so its
    // terminationHandler can tell "we did this on purpose" apart from a real
    // failure and skip the retry/failed-state logic entirely.
    private var intentionalStop: Set<String> = []

    private var depots = DepotTracker(sizes: [:])
    private var speedTimer: Timer?
    private var speedTrackingID: String?
    private var speedWindow: [(bytes: Int64, at: Date)] = []
    private var terminationObserver: NSObjectProtocol?

    private var storeURL: URL { MistEnv.supportDir.appendingPathComponent("downloads.json") }

    init(steamAppsDir: URL) {
        self.steamAppsDir = steamAppsDir
        restore()
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
            self?.shutDown()
        }
    }

    private func shutDown() {
        guard let proc = process, proc.isRunning, let id = runningID else { return }
        intentionalStop.insert(id)
        let pid = proc.processIdentifier
        if queue.first(where: { $0.id == id })?.source == .epic {
            Self.signalTree(pid, SIGINT)
        } else {
            proc.terminate()
        }
        let deadline = Date().addingTimeInterval(3)
        while proc.isRunning && Date() < deadline { usleep(50_000) }
        if proc.isRunning { Self.signalTree(pid, SIGKILL) }
        persist()
    }

    func enqueue(game: Game, folder: URL, size: InstallSize?) {
        guard !queue.contains(where: { $0.id == game.id && $0.pubfileID == nil }) else { return }
        let target = game.source == .epic ? folder : steamTarget(for: game, in: folder)
        let cover = game.imageURL.isEmpty ? SteamLibraryService.coverURL(forAppID: game.id) : game.imageURL
        var item = DownloadQueueItem(id: game.id, appid: game.id, name: game.name, pubfileID: nil,
                                     coverURL: URL(string: cover))
        item.source = game.source
        item.folder = target.path
        item.size = size
        if game.source != .epic, Self.isAbsentOrEmpty(target) { item.cleanupPath = target.path }
        queue.append(item)
        persist()
        processQueueIfIdle()
    }

    // Workshop items share the exact same queue/retry machinery as base games —
    // the only difference is the "-pubfile" flag and a workshop-shaped destination
    // folder instead of steamapps/common.
    //
    // Caveat: this places files where Steam's own client would (steamapps/workshop/
    // content/<appid>/<pubfileid>/), but whether a given game actually reads mods
    // from there is entirely up to that game — many query Steam's ISteamUGC API at
    // runtime instead of scanning the folder directly, and Mist doesn't (and can't,
    // without running a real Steam client) implement that API. Works for games that
    // load workshop content straight off disk; does nothing for ones that don't.
    func enqueueWorkshopItem(appid: String, pubfileID: String, gameName: String) {
        let id = "\(appid):\(pubfileID)"
        guard !queue.contains(where: { $0.id == id }) else { return }
        let target = steamAppsDir.appendingPathComponent("workshop/content/\(appid)/\(pubfileID)")
        var item = DownloadQueueItem(id: id, appid: appid, name: "\(gameName) Workshop item \(pubfileID)",
                                     pubfileID: pubfileID, coverURL: nil)
        item.folder = target.path
        if Self.isAbsentOrEmpty(target) { item.cleanupPath = target.path }
        queue.append(item)
        persist()
        processQueueIfIdle()
    }

    func resumeAfterLaunch() {
        processQueueIfIdle()
    }

    private func processQueueIfIdle() {
        guard activeID == nil, let next = queue.first(where: { $0.state == .queued }) else { return }
        start(id: next.id)
    }

    private func start(id: String) {
        guard let idx = queue.firstIndex(where: { $0.id == id }) else { return }
        queue[idx].state = .downloading
        queue[idx].statusText = "Preparing"
        queue[idx].progress = nil
        queue[idx].bytesPerSecond = nil
        queue[idx].etaSeconds = nil
        activeID = id
        attempt += 1
        let current = attempt
        connectionRetryCount = 0
        recentOutputLines = []
        persist()
        let item = queue[idx]

        Task { @MainActor in
            guard self.attempt == current else { return }
            if item.source == .epic {
                self.runLegendary(id: id)
                return
            }
            do {
                try await DepotDownloaderManager.ensureInstalled { status in
                    Task { @MainActor in self.setStatus(status, for: id) }
                }
            } catch {
                self.finishWithFailure(id: id, message: error.localizedDescription)
                return
            }
            guard self.attempt == current, self.activeID == id else { return }
            if item.pubfileID == nil, item.size == nil {
                self.setStatus("Checking size", for: id)
                let size = await Self.measureSteam(appid: item.appid)
                guard self.attempt == current, self.activeID == id,
                      let idx = self.queue.firstIndex(where: { $0.id == id }) else { return }
                self.queue[idx].size = size
                self.persist()
            }
            guard self.attempt == current, self.activeID == id else { return }
            self.runDepotDownloader(id: id)
        }
    }

    private func setStatus(_ text: String, for id: String) {
        guard let idx = queue.firstIndex(where: { $0.id == id }), queue[idx].state == .downloading else { return }
        queue[idx].statusText = text
    }

    private func runDepotDownloader(id: String) {
        guard let idx = queue.firstIndex(where: { $0.id == id }) else { return }
        let item = queue[idx]
        guard let account = Self.sessionAccountName() else {
            finishWithFailure(id: id, message: "Sign in to Steam to download games.")
            return
        }
        let installDir = URL(fileURLWithPath: item.folder)
        do {
            try FileManager.default.createDirectory(at: installDir, withIntermediateDirectories: true)
        } catch {
            finishWithFailure(id: id, message: "Mist can't write to \(installDir.deletingLastPathComponent().path).")
            return
        }
        queue[idx].statusText = "Connecting to Steam"
        depots = DepotTracker(sizes: item.size?.parts ?? [:])

        // Single-login: our patched DepotDownloader seeds Mist's own persistent
        // session token (passed via MIST_REFRESH_TOKEN) into its login store, so
        // "-username <account> -remember-password" logs in non-interactively with
        // Mist's one QR sign-in — no separate DepotDownloader QR scan, ever.
        var args = ["-app", item.appid, "-os", "windows", "-dir", installDir.path,
                    "-username", account, "-remember-password"]
        if let pubfileID = item.pubfileID { args += ["-pubfile", pubfileID] }

        let proc = Process()
        proc.executableURL = DepotDownloaderManager.installPath
        proc.arguments = args
        var env = ProcessInfo.processInfo.environment
        if let token = Self.sessionRefreshToken() { env["MIST_REFRESH_TOKEN"] = token }
        proc.environment = env
        proc.standardInput = FileHandle.nullDevice

        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = outPipe
        let buffer = LineBuffer()
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            let lines = buffer.lines(from: data)
            guard !lines.isEmpty else { return }
            DispatchQueue.main.async {
                lines.forEach { self?.handleSteamLine($0, id: id) }
            }
        }

        proc.terminationHandler = { [weak self] p in
            outPipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                guard let self else { return }
                let wasIntentional = self.intentionalStop.remove(id) != nil
                // Guard every piece of "this was the active download" cleanup on
                // identity/id checks — by the time this fires, a pause() may have
                // already moved the queue on to a different active item, and
                // blindly clearing shared state here would stomp on it.
                if self.process === p {
                    self.process = nil
                    self.runningID = nil
                }
                self.stopSpeedTracking(for: id)
                if wasIntentional {
                    // pause()/cancel() already updated queue state (or removed
                    // the item) — nothing left to do.
                    return
                }

                if p.terminationStatus == 0 {
                    self.connectionRetryCount = 0
                    if self.activeID == id { self.activeID = nil }
                    if let problem = Self.problemWithSteamInstall(item, at: installDir) {
                        self.finishWithFailure(id: id, message: problem)
                    } else {
                        self.complete(id: id)
                    }
                    return
                }

                let looksLikeConnectionHiccup = Self.connectionFailureMarkers.contains { marker in
                    self.recentOutputLines.contains { $0.contains(marker) }
                }
                if looksLikeConnectionHiccup && self.connectionRetryCount < self.maxConnectionRetries {
                    self.connectionRetryCount += 1
                    if let idx = self.queue.firstIndex(where: { $0.id == id }) {
                        self.queue[idx].statusText = "Reconnecting to Steam (\(self.connectionRetryCount) of \(self.maxConnectionRetries))"
                        self.queue[idx].progress = nil
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                        guard let idx = self.queue.firstIndex(where: { $0.id == id }), self.queue[idx].state == .downloading,
                              self.activeID == id else { return }
                        self.runDepotDownloader(id: id)
                    }
                } else {
                    self.connectionRetryCount = 0
                    self.finishWithFailure(id: id, message: Self.explainSteamFailure(self.recentOutputLines, status: p.terminationStatus))
                }
            }
        }

        do {
            try proc.run()
            process = proc
            runningID = id
            startSpeedTracking(id: id, installDir: installDir)
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            finishWithFailure(id: id, message: "Couldn't start the Steam downloader: \(error.localizedDescription)")
        }
    }

    // DepotDownloader prints "NN.NN% path/to/file" per chunk — the only line
    // type treated as real, user-facing progress.
    private static let percentRegex = try? NSRegularExpression(pattern: "^\\s*(\\d+(?:\\.\\d+)?)%")
    private static let depotStartRegex = try? NSRegularExpression(pattern: "^Downloading depot (\\d+)$")
    private static let depotDoneRegex = try? NSRegularExpression(pattern: "^Depot (\\d+) - Downloaded")

    private func handleSteamLine(_ line: String, id: String) {
        recentOutputLines.append(line)
        if recentOutputLines.count > maxRecentLines { recentOutputLines.removeFirst() }
        guard let idx = queue.firstIndex(where: { $0.id == id }), queue[idx].state == .downloading else { return }

        if let percent = Self.capture(Self.percentRegex, in: line).flatMap(Double.init) {
            queue[idx].progress = depots.overall(percent)
            queue[idx].statusText = "Downloading"
        } else if let depot = Self.capture(Self.depotStartRegex, in: line) {
            depots.current = depot
            queue[idx].statusText = "Downloading"
        } else if let depot = Self.capture(Self.depotDoneRegex, in: line) {
            depots.finished.insert(depot)
            if let fraction = depots.finishedFraction { queue[idx].progress = fraction }
        } else if line.hasPrefix("Connecting to Steam3") || line.hasPrefix("Logging") {
            queue[idx].statusText = "Connecting to Steam"
        } else if line.hasPrefix("Processing depot") || line.hasPrefix("Got manifest") || line.hasSuffix(" manifest") {
            queue[idx].statusText = "Reading file list"
        } else if line.hasPrefix("Pre-allocating") {
            queue[idx].statusText = "Preparing files"
        } else if line.hasPrefix("Validating") {
            queue[idx].statusText = "Checking files"
        } else if line.hasPrefix("Total downloaded") {
            queue[idx].progress = 1
            queue[idx].statusText = "Finishing"
        }
    }

    private func runLegendary(id: String) {
        guard let idx = queue.firstIndex(where: { $0.id == id }) else { return }
        let item = queue[idx]
        guard FileManager.default.isExecutableFile(atPath: legendaryPath) else {
            finishWithFailure(id: id, message: "The Epic launcher (legendary) isn't installed.")
            return
        }
        do {
            try FileManager.default.createDirectory(atPath: item.folder, withIntermediateDirectories: true)
        } catch {
            finishWithFailure(id: id, message: "Mist can't write to \(item.folder).")
            return
        }
        queue[idx].statusText = "Connecting to Epic"

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: legendaryPath)
        proc.arguments = ["-y", "install", item.appid, "--base-path", item.folder,
                          "--platform", "Windows", "--skip-sdl"]
        proc.standardInput = FileHandle.nullDevice
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = outPipe
        let buffer = LineBuffer()
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            let lines = buffer.lines(from: data)
            guard !lines.isEmpty else { return }
            DispatchQueue.main.async {
                lines.forEach { self?.handleEpicLine($0, id: id) }
            }
        }

        proc.terminationHandler = { [weak self] p in
            outPipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                guard let self else { return }
                let wasIntentional = self.intentionalStop.remove(id) != nil
                if self.process === p {
                    self.process = nil
                    self.runningID = nil
                }
                if wasIntentional { return }
                if self.activeID == id { self.activeID = nil }
                if p.terminationStatus == 0 {
                    self.complete(id: id)
                } else {
                    self.finishWithFailure(id: id, message: Self.explainEpicFailure(self.recentOutputLines, status: p.terminationStatus))
                }
            }
        }

        do {
            try proc.run()
            process = proc
            runningID = id
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            finishWithFailure(id: id, message: "Couldn't start the Epic launcher: \(error.localizedDescription)")
        }
    }

    private static let epicProgressRegex = try? NSRegularExpression(pattern: "Progress: (\\d+(?:\\.\\d+)?)%")
    private static let epicETARegex = try? NSRegularExpression(pattern: "ETA: (\\d+:\\d+:\\d+)")
    private static let epicSpeedRegex = try? NSRegularExpression(pattern: "\\+ Download\\s*-\\s*(\\d+(?:\\.\\d+)?) MiB/s")
    private static let epicPathRegex = try? NSRegularExpression(pattern: "Install path: (.+)$")
    private static let epicSizeRegex = try? NSRegularExpression(pattern: "Install size: (\\d+(?:\\.\\d+)?) MiB")

    private func handleEpicLine(_ line: String, id: String) {
        recentOutputLines.append(line)
        if recentOutputLines.count > maxRecentLines { recentOutputLines.removeFirst() }
        guard let idx = queue.firstIndex(where: { $0.id == id }), queue[idx].state == .downloading else { return }

        if let percent = Self.capture(Self.epicProgressRegex, in: line).flatMap(Double.init) {
            queue[idx].progress = min(1, percent / 100)
            queue[idx].statusText = "Downloading"
        } else if let eta = Self.capture(Self.epicETARegex, in: line) {
            let parts = eta.split(separator: ":").compactMap { Double($0) }
            if parts.count == 3 { queue[idx].etaSeconds = parts[0] * 3600 + parts[1] * 60 + parts[2] }
        } else if let speed = Self.capture(Self.epicSpeedRegex, in: line).flatMap(Double.init) {
            queue[idx].bytesPerSecond = speed * 1_048_576
        } else if let path = Self.capture(Self.epicPathRegex, in: line) {
            let target = URL(fileURLWithPath: path.trimmingCharacters(in: .whitespaces))
            if queue[idx].cleanupPath == nil, Self.isAbsentOrEmpty(target),
               target.path.hasPrefix(queue[idx].folder + "/") {
                queue[idx].cleanupPath = target.path
                persist()
            }
        } else if let mib = Self.capture(Self.epicSizeRegex, in: line).flatMap(Double.init), queue[idx].size == nil {
            queue[idx].size = InstallSize(total: Int64(mib * 1_048_576))
        } else if line.contains("previously interrupted download") {
            queue[idx].statusText = "Resuming"
        } else if line.contains("Verifying") {
            queue[idx].statusText = "Checking files"
        } else if line.contains("Finished installation") || line.contains("has been installed") {
            queue[idx].progress = 1
            queue[idx].statusText = "Finishing"
        }
    }

    private static func capture(_ regex: NSRegularExpression?, in line: String) -> String? {
        guard let regex,
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[range])
    }

    private func complete(id: String) {
        guard let idx = queue.firstIndex(where: { $0.id == id }) else { return }
        queue[idx].progress = 1
        queue[idx].statusText = "Finishing"
        queue[idx].bytesPerSecond = nil
        queue[idx].etaSeconds = nil
        let item = queue[idx]
        let finalize: () -> Void = { [weak self] in
            guard let self else { return }
            self.queue.removeAll { $0.id == id }
            self.persist()
            self.processQueueIfIdle()
        }
        let record: () -> Void = { [weak self] in
            guard let self else { return }
            if let onFinished = self.onFinished {
                onFinished(item, finalize)
            } else {
                finalize()
            }
        }
        guard item.source == .steam, item.pubfileID == nil else {
            record()
            return
        }
        let folder = URL(fileURLWithPath: item.folder)
        let steamAppsDir = self.steamAppsDir
        DispatchQueue.global(qos: .utility).async {
            let size = Self.directorySize(folder)
            DispatchQueue.main.async {
                MistManifest.add(MistInstalledGame(appid: item.appid, name: item.name,
                                                   installDir: folder.path, sizeBytes: size),
                                 steamAppsDir: steamAppsDir)
                record()
            }
        }
    }

    private func finishWithFailure(id: String, message: String) {
        guard let idx = queue.firstIndex(where: { $0.id == id }) else { return }
        queue[idx].state = .failed(message)
        queue[idx].progress = nil
        queue[idx].bytesPerSecond = nil
        queue[idx].etaSeconds = nil
        if activeID == id { activeID = nil }
        stopSpeedTracking(for: id)
        persist()
        processQueueIfIdle()
    }

    /// Cancels the active download but leaves its partial files on disk and
    /// keeps it in the queue as `.paused` — DepotDownloader validates existing
    /// chunks by checksum on the next run, so resuming just means re-invoking it
    /// with the same args, not any byte-range logic of our own.
    func pause(id: String) {
        guard let idx = queue.firstIndex(where: { $0.id == id }), queue[idx].state == .downloading else { return }
        stopRunning(id)
        queue[idx].state = .paused
        queue[idx].statusText = "Paused"
        queue[idx].bytesPerSecond = nil
        queue[idx].etaSeconds = nil
        stopSpeedTracking(for: id)
        if activeID == id { activeID = nil }
        persist()
        processQueueIfIdle()
    }

    /// Jumps the item to the front of the queue and starts it immediately if
    /// nothing else is downloading. Also used to retry a failed item.
    func resume(id: String) {
        guard let idx = queue.firstIndex(where: { $0.id == id }), isResumable(queue[idx]) else { return }
        var item = queue.remove(at: idx)
        item.state = .queued
        item.statusText = ""
        queue.insert(item, at: 0)
        persist()
        processQueueIfIdle()
    }

    func retry(id: String) { resume(id: id) }

    func cancel(id: String) {
        guard let item = queue.first(where: { $0.id == id }) else { return }
        let running = runningID == id ? process : nil
        stopRunning(id)
        stopSpeedTracking(for: id)
        if activeID == id { activeID = nil }
        queue.removeAll { $0.id == id }
        persist()
        Self.removeLeftovers(of: item, after: running, steamAppsDir: steamAppsDir)
        processQueueIfIdle()
    }

    func moveUp(id: String) {
        guard let idx = queue.firstIndex(where: { $0.id == id }), idx > 0 else { return }
        queue.swapAt(idx, idx - 1)
        persist()
    }

    func moveDown(id: String) {
        guard let idx = queue.firstIndex(where: { $0.id == id }), idx < queue.count - 1 else { return }
        queue.swapAt(idx, idx + 1)
        persist()
    }

    private func isResumable(_ item: DownloadQueueItem) -> Bool {
        if item.state == .paused { return true }
        if case .failed = item.state { return true }
        return false
    }

    private func stopRunning(_ id: String) {
        guard runningID == id, let proc = process, proc.isRunning else { return }
        intentionalStop.insert(id)
        let isEpic = queue.first(where: { $0.id == id })?.source == .epic
        if isEpic {
            let pid = proc.processIdentifier
            Self.signalTree(pid, SIGINT)
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                if proc.isRunning { Self.signalTree(pid, SIGTERM) }
            }
        } else {
            proc.terminate()
        }
    }

    private static func signalTree(_ pid: pid_t, _ signal: Int32) {
        var pids: [pid_t] = [pid]
        var index = 0
        while index < pids.count {
            pids += childProcesses(of: pids[index])
            index += 1
        }
        for target in pids.reversed() { kill(target, signal) }
    }

    private static func childProcesses(of pid: pid_t) -> [pid_t] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-P", String(pid)]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { pid_t($0) }
    }

    private static func removeLeftovers(of item: DownloadQueueItem, after running: Process?, steamAppsDir: URL) {
        let resumeFile = item.source == .epic
            ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/legendary/tmp/\(item.appid).resume")
            : nil
        guard item.cleanupPath != nil || resumeFile != nil else { return }
        DispatchQueue.global(qos: .utility).async {
            running?.waitUntilExit()
            if let path = item.cleanupPath, isDisposable(path, of: item, steamAppsDir: steamAppsDir) {
                try? FileManager.default.removeItem(atPath: path)
            }
            if let resumeFile { try? FileManager.default.removeItem(at: resumeFile) }
        }
    }

    private static func isDisposable(_ path: String, of item: DownloadQueueItem, steamAppsDir: URL) -> Bool {
        let target = URL(fileURLWithPath: path).standardizedFileURL.path
        let parent = URL(fileURLWithPath: item.folder).standardizedFileURL.path
        let insideDownload = target == parent || target.hasPrefix(parent + "/")
        let claimed = MistManifest.load(steamAppsDir: steamAppsDir).contains {
            URL(fileURLWithPath: $0.installDir).standardizedFileURL.path == target
        }
        return insideDownload && !claimed && target.split(separator: "/").count > 2
    }

    private static func isAbsentOrEmpty(_ url: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return true }
        let contents = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
        return contents.allSatisfy { $0 == ".DS_Store" }
    }

    private func steamTarget(for game: Game, in folder: URL) -> URL {
        let fm = FileManager.default
        let preferred = folder.appendingPathComponent(wineSafeDirName(game.name))
        guard !Self.isAbsentOrEmpty(preferred) else { return preferred }
        let claim = MistManifest.load(steamAppsDir: steamAppsDir).first {
            URL(fileURLWithPath: $0.installDir).standardizedFileURL.path == preferred.standardizedFileURL.path
        }
        if let claim { return claim.appid == game.id ? preferred : uniqueTarget(for: game, in: folder) }
        let earlierDownload = fm.fileExists(atPath: preferred.appendingPathComponent(".DepotDownloader").path)
        return earlierDownload ? preferred : uniqueTarget(for: game, in: folder)
    }

    private func uniqueTarget(for game: Game, in folder: URL) -> URL {
        folder.appendingPathComponent(wineSafeDirName("\(game.name) \(game.id)"))
    }

    private static func problemWithSteamInstall(_ item: DownloadQueueItem, at folder: URL) -> String? {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                         options: [.skipsHiddenFiles]) else {
            return "The downloaded files couldn't be found."
        }
        var hasFiles = false
        for case let url as URL in walker {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            hasFiles = true
            if item.pubfileID != nil || url.pathExtension.lowercased() == "exe" { return nil }
        }
        if !hasFiles { return "Steam didn't deliver any files. This game may not have a Windows version for your account." }
        return "The download has no Windows program in it, so Mist can't start this game."
    }

    private static func explainSteamFailure(_ lines: [String], status: Int32) -> String {
        let text = lines.joined(separator: "\n")
        if text.contains("No space left on device") || text.contains("Disk full") {
            return "Not enough disk space at the install location."
        }
        if text.contains("Access to the path") || text.contains("Permission denied") || text.contains("UnauthorizedAccess") {
            return "Mist can't write to the install location."
        }
        if text.contains("is not available from this account") || text.contains("No subscription") {
            return "This Steam account can't download this game."
        }
        if text.contains("InvalidPassword") || text.contains("Enter account password") || text.contains("AccessDenied") || text.contains("Expired") {
            return "Your Steam sign-in expired. Sign in again in Settings."
        }
        if connectionFailureMarkers.contains(where: { text.contains($0) }) {
            return "Couldn't reach Steam. Check your connection and try again."
        }
        if let last = lines.last(where: { !$0.hasSuffix("%") && !$0.contains("% ") }) {
            return "Download failed: \(last)"
        }
        return "Download failed (exit \(status))."
    }

    private static func explainEpicFailure(_ lines: [String], status: Int32) -> String {
        let text = lines.joined(separator: "\n")
        if text.contains("No space left on device") || text.contains("Not enough available disk space") {
            return "Not enough disk space at the install location."
        }
        if text.contains("Permission denied") {
            return "Mist can't write to the install location."
        }
        if text.contains("No saved credentials") || text.contains("Login failed") || text.contains("not logged in") {
            return "Your Epic sign-in expired. Sign in again in Settings."
        }
        if let last = lines.last(where: { $0.contains("ERROR") || $0.contains("Error") }) {
            return "Install failed: \(last)"
        }
        return "Install failed (exit \(status))."
    }

    private func startSpeedTracking(id: String, installDir: URL) {
        speedTrackingID = id
        speedWindow = []
        speedTimer?.invalidate()
        speedTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self, self.speedTrackingID == id,
                  let idx = self.queue.firstIndex(where: { $0.id == id }) else { return }
            if let bytes = self.queue[idx].downloadedBytes {
                self.recordSpeedSample(bytes, for: id)
                return
            }
            DispatchQueue.global(qos: .utility).async {
                let bytes = Self.allocatedSize(installDir)
                DispatchQueue.main.async { self.recordSpeedSample(bytes, for: id) }
            }
        }
    }

    private func recordSpeedSample(_ bytes: Int64, for id: String) {
        guard speedTrackingID == id, let idx = queue.firstIndex(where: { $0.id == id }) else { return }
        speedWindow.append((bytes, Date()))
        if speedWindow.count > 8 { speedWindow.removeFirst() }
        guard let first = speedWindow.first, let last = speedWindow.last else { return }
        let elapsed = last.at.timeIntervalSince(first.at)
        guard elapsed >= 4.5 else { return }
        let speed = max(0, Double(last.bytes - first.bytes) / elapsed)
        queue[idx].bytesPerSecond = speed
        if speed > 0, let total = queue[idx].size?.total {
            queue[idx].etaSeconds = max(0, Double(total - last.bytes)) / speed
        } else if speed > 0, let progress = queue[idx].progress, progress > 0.02 {
            queue[idx].etaSeconds = max(0, Double(last.bytes) / progress - Double(last.bytes)) / speed
        } else {
            queue[idx].etaSeconds = nil
        }
    }

    private func stopSpeedTracking(for id: String) {
        guard speedTrackingID == id else { return }
        speedTimer?.invalidate()
        speedTimer = nil
        speedWindow = []
        speedTrackingID = nil
    }

    private func persist() {
        let stored = queue.filter { $0.state != .done }.map { item -> StoredDownload in
            var failure: String?
            if case .failed(let message) = item.state { failure = message }
            return StoredDownload(id: item.id, appid: item.appid, name: item.name, pubfileID: item.pubfileID,
                                  coverURL: item.coverURL, source: item.source, folder: item.folder,
                                  cleanupPath: item.cleanupPath, size: item.size, progress: item.progress,
                                  paused: item.state == .paused, failure: failure)
        }
        guard let data = try? JSONEncoder().encode(stored) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    private func restore() {
        guard let data = try? Data(contentsOf: storeURL),
              let stored = try? JSONDecoder().decode([StoredDownload].self, from: data) else { return }
        queue = stored.map { entry in
            var item = DownloadQueueItem(id: entry.id, appid: entry.appid, name: entry.name,
                                         pubfileID: entry.pubfileID, coverURL: entry.coverURL)
            item.source = entry.source
            item.folder = entry.folder
            item.cleanupPath = entry.cleanupPath
            item.size = entry.size
            item.progress = entry.progress
            if let failure = entry.failure {
                item.state = .failed(failure)
            } else if entry.paused {
                item.state = .paused
                item.statusText = "Paused"
            }
            return item
        }
    }

    static func measure(_ game: Game) async -> InstallSize? {
        switch game.source {
        case .steam: return await measureSteam(appid: game.id)
        case .epic: return await measureEpic(appName: game.id)
        case .custom: return nil
        }
    }

    static func measureSteam(appid: String) async -> InstallSize? {
        guard let account = sessionAccountName() else { return nil }
        if !DepotDownloaderManager.isInstalled {
            try? await DepotDownloaderManager.ensureInstalled { _ in }
        }
        guard DepotDownloaderManager.isInstalled else { return nil }
        let token = sessionRefreshToken()
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let fm = FileManager.default
                let temp = fm.temporaryDirectory.appendingPathComponent("mist-size-\(UUID().uuidString)")
                defer { try? fm.removeItem(at: temp) }
                try? fm.createDirectory(at: temp, withIntermediateDirectories: true)
                let p = Process()
                p.executableURL = DepotDownloaderManager.installPath
                p.arguments = ["-app", appid, "-os", "windows", "-dir", temp.path, "-username", account,
                               "-remember-password", "-manifest-only",
                               "-loginid", String(UInt32.random(in: 1_000_000...4_000_000_000))]
                var env = ProcessInfo.processInfo.environment
                if let token { env["MIST_REFRESH_TOKEN"] = token }
                p.environment = env
                p.standardInput = FileHandle.nullDevice
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                guard runToCompletion(p, timeout: 60) else {
                    continuation.resume(returning: nil)
                    return
                }
                var parts: [String: Int64] = [:]
                let files = (try? fm.contentsOfDirectory(atPath: temp.path)) ?? []
                for file in files where file.hasPrefix("manifest_") && file.hasSuffix(".txt") {
                    let depot = file.split(separator: "_").dropFirst().first.map(String.init) ?? file
                    guard let text = try? String(contentsOf: temp.appendingPathComponent(file), encoding: .utf8),
                          let regex = try? NSRegularExpression(pattern: "Total bytes on disk\\s*:\\s*(\\d+)"),
                          let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                          let range = Range(match.range(at: 1), in: text),
                          let bytes = Int64(text[range]) else { continue }
                    parts[depot] = bytes
                }
                let total = parts.values.reduce(0, +)
                continuation.resume(returning: total > 0 ? InstallSize(total: total, parts: parts) : nil)
            }
        }
    }

    static func measureEpic(appName: String) async -> InstallSize? {
        guard FileManager.default.isExecutableFile(atPath: legendaryPath) else { return nil }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: legendaryPath)
                p.arguments = ["info", appName, "--json", "--platform", "Windows"]
                let pipe = Pipe()
                p.standardInput = FileHandle.nullDevice
                p.standardOutput = pipe
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch {
                    continuation.resume(returning: nil)
                    return
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let manifest = json["manifest"] as? [String: Any],
                      let size = (manifest["disk_size"] as? NSNumber)?.int64Value, size > 0 else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: InstallSize(total: size))
            }
        }
    }

    private static func runToCompletion(_ process: Process, timeout: TimeInterval) -> Bool {
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return false }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return false
        }
        return process.terminationStatus == 0
    }

    // Mist's own persistent refresh token, read from the session file — passed to
    // our patched DepotDownloader so downloads reuse the single QR login.
    private static func sessionRefreshToken() -> String? {
        sessionValue("refreshToken")
    }

    private static func sessionAccountName() -> String? {
        sessionValue("accountName")
    }

    private static func sessionValue(_ key: String) -> String? {
        let url = MistEnv.supportDir.appendingPathComponent("steam_session.json")
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let value = obj[key] as? String, !value.isEmpty else { return nil }
        return value
    }

    private static func directorySize(_ url: URL) -> Int64 {
        guard let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in en {
            total += Int64((try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }

    private static func allocatedSize(_ url: URL) -> Int64 {
        guard let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in en {
            total += Int64((try? fileURL.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}

// MARK: - D3DMetal provider (Apple's Direct3D→Metal, for D3D11/D3D12 titles)

// Mist's bundled Wine engine renders D3D only through wined3d, whose Vulkan path
// (via the bundled MoltenVK) is too weak on Apple Silicon for many modern games —
// they fail at graphics init. Apple's D3DMetal fixes this, but it's proprietary and
// can't be redistributed. Instead we detect it on the user's machine, from either a
// Game Porting Toolkit install or a CrossOver install (both ship the same
// "apple_gptk" D3DMetal), and launch through that when present.
struct D3DMetalProvider {
    let name: String            // human label, e.g. "CrossOver"
    let wineBin: String         // wine/wineloader to exec
    let wineserverBin: String
    let prefixSuffix: String    // dedicated prefix suffix so we never touch the main one
    let extraEnv: [String: String]

    static func detect() -> D3DMetalProvider? {
        let fm = FileManager.default
        // 1) Apple's Game Porting Toolkit — its Wine bundles D3DMetal internally, so
        //    no extra wiring is needed beyond pointing PATH at it.
        let gptk = "/Applications/Game Porting Toolkit.app/Contents/Resources/wine/bin/wine64"
        if fm.fileExists(atPath: gptk) {
            let bin = (gptk as NSString).deletingLastPathComponent
            return D3DMetalProvider(
                name: "Game Porting Toolkit", wineBin: gptk,
                wineserverBin: "\(bin)/wineserver", prefixSuffix: "-gptk",
                extraEnv: ["PATH": "\(bin):/usr/bin:/bin"])
        }
        // 2) CrossOver ships the same D3DMetal under lib64/apple_gptk, but its Wine
        //    finds it only when we wire WINEDLLPATH + libd3dshared + the framework
        //    path by hand (CrossOver's own `wine` wrapper refuses to run outside a
        //    CrossOver bottle, so we drive wineloader directly). This recipe is
        //    verified to bring up a real D3D11 device under D3DMetal.
        let cx = "/Applications/CrossOver.app/Contents/SharedSupport/CrossOver"
        let loader = "\(cx)/bin/wineloader"
        let gptkWin = "\(cx)/lib64/apple_gptk/wine/x86_64-windows"
        if fm.fileExists(atPath: loader), fm.fileExists(atPath: gptkWin) {
            return D3DMetalProvider(
                name: "CrossOver", wineBin: loader,
                wineserverBin: "\(cx)/bin/wineserver", prefixSuffix: "-cx",
                extraEnv: [
                    "CX_ROOT": cx,
                    "WINELOADER": loader,
                    "WINESERVER": "\(cx)/bin/wineserver",
                    "WINEDLLPATH": "\(gptkWin):\(cx)/lib/wine/x86_64-windows:\(cx)/lib/wine/i386-windows",
                    "DYLD_LIBRARY_PATH": "\(cx)/lib64:\(cx)/lib",
                    "DYLD_FALLBACK_FRAMEWORK_PATH": "\(cx)/lib64/apple_gptk/external",
                    "CX_APPLEGPTK_LIBD3DSHARED_PATH": "\(cx)/lib64/apple_gptk/external/libd3dshared.dylib",
                ])
        }
        return nil
    }
}

// MARK: - Wine/Game Process Manager

class ProcessManager: ObservableObject {
    enum LaunchPhase: Equatable {
        case idle
        case preparing
        case running
        case failed(String)
        case ended
    }

    @Published private(set) var phase: LaunchPhase = .idle
    @Published var currentGame: Game?
    @Published var outputLog: String = ""
    @Published var launchedAt: Date?      // when the current/last session started
    @Published var endedAt: Date?         // when it ended (for the session summary)

    var isRunning: Bool { phase == .running }
    var isActive: Bool { phase == .preparing || phase == .running }

    private var process: Process?
    private var dialogKillerTimer: Timer?
    private var session = 0
    private var pendingLaunch: (session: Int, game: Game, mode: LaunchMode)?
    private let library: GameLibrary

    init(library: GameLibrary) {
        self.library = library
    }

    enum LaunchMode: String {
        case normal = "Normal"
        case noEAC = "No Anti-Cheat (Offline)"
        case gptk = "GPTK (Offline)"
    }

    func launchGame(_ game: Game, mode: LaunchMode = .normal) {
        guard !isActive else { return }
        beginSession(game, mode: mode)
        performLaunch(game, mode: mode)
    }

    func switchGame(to game: Game, mode: LaunchMode = .normal) {
        let previous = phase == .running ? process : nil
        beginSession(game, mode: mode)
        guard let previous, previous.isRunning else {
            performLaunch(game, mode: mode)
            return
        }
        let token = session
        pendingLaunch = (token, game, mode)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            previous.terminate()
            MistEnv.killWineserver()
            previous.waitUntilExit()
            DispatchQueue.main.async { self?.launchPending(token) }
        }
    }

    private func launchPending(_ token: Int) {
        guard session == token, let next = pendingLaunch, next.session == token else { return }
        pendingLaunch = nil
        performLaunch(next.game, mode: next.mode)
    }

    private func beginSession(_ game: Game, mode: LaunchMode) {
        session += 1
        pendingLaunch = nil
        currentGame = game
        launchedAt = nil
        endedAt = nil
        phase = .preparing
        outputLog = "Launching \(game.name) [\(mode.rawValue)]...\n"
    }

    private func fail(_ message: String) {
        outputLog += "ERROR: \(message)\n"
        phase = .failed(message)
    }

    private func performLaunch(_ game: Game, mode: LaunchMode) {
        switch game.source {
        case .steam, .custom:
            // Steam games (and custom apps) always run their .exe directly under
            // Wine — Mist never runs the actual Steam client under Wine (login and
            // downloads are both native; see SteamAuthManager / DownloadManager),
            // so "normal" and "no EAC" are the same thing here. Custom apps have no
            // anti-cheat/legendary concept either, so they follow the same path.
            switch mode {
            case .gptk:
                launchGameGPTK(game)
            case .noEAC, .normal:
                launchGameDirect(game)
            }
        case .epic:
            switch mode {
            case .noEAC:
                launchGameDirect(game)
            case .normal, .gptk:
                // Use legendary for the launch (handles Epic auth / cloud saves),
                // pointing it at D3DMetal (GPTK/CrossOver) when available (reliable for D3D12).
                guard FileManager.default.isExecutableFile(atPath: legendaryPath) else {
                    fail("The Epic launcher (legendary) isn't installed.")
                    return
                }
                let provider = D3DMetalProvider.detect()
                let wineBin = provider?.wineBin ?? MistEnv.wineBinary.path
                var env: [String: String]
                if let provider {
                    env = ProcessInfo.processInfo.environment
                    env["WINEPREFIX"] = MistEnv.winePrefix.path
                    env["WINEARCH"] = "win64"
                    if env["WINEDEBUG"] == nil { env["WINEDEBUG"] = "-all" }
                    env["WINEMSYNC"] = "1"
                    env["WINEESYNC"] = "1"
                    // Force builtin DirectX DLLs so D3DMetal handles rendering
                    env["WINEDLLOVERRIDES"] = "d3d9,d3d10,d3d10core,d3d11,d3d12,d3d12core,dxgi=b"
                    env["PATH"] = "\((provider.wineBin as NSString).deletingLastPathComponent):/usr/bin:/bin"
                    for (k, v) in provider.extraEnv { env[k] = v }
                } else {
                    env = MistEnv.baseEnvironment()
                }
                runProcess(path: legendaryPath, arguments: [
                    "launch", game.id,
                    "--wine", wineBin,
                    "--wine-prefix", MistEnv.winePrefix.path,
                ] + GameSettingsStore.tokenize(GameSettingsStore.customArgs(for: game.id)), env: env)
            }
        }
    }

    // Offline/singleplayer: run the game's main exe directly under the bundled Wine
    // with the null EOS anti-cheat client (no anti-cheat — offline only).
    private func launchGameDirect(_ game: Game) {
        let exe: String
        if game.source == .custom {
            guard let customExe = game.customExePath, FileManager.default.fileExists(atPath: customExe) else {
                fail("The app was moved or deleted. Use Locate to point Mist at it again.")
                return
            }
            exe = customExe
            CustomAppsManifest.recordLastPlayed(id: game.id, supportDir: MistEnv.supportDir)
        } else {
            guard FileManager.default.fileExists(atPath: game.installDir),
                  let found = findMainExe(in: game.installDir) else {
                outputLog += "Install folder: \(game.installDir)\n"
                fail("Couldn't find the game's executable.")
                return
            }
            exe = found
        }
        outputLog += "Exe: \(exe)\n\n"
        var env = MistEnv.baseEnvironment()
        // Bundled DXVK-macOS renders D3D10/11 far better than wined3d on Apple
        // Silicon (native "Apple M2" D3D11 device). Deploy it into the prefix and
        // point the overrides at it; d3d12/d3d9 stay on wine's builtins.
        if DXVKManager.isBundled {
            DXVKManager.deployIfNeeded()
            env["WINEDLLOVERRIDES"] = DXVKManager.overrides
            outputLog += "Renderer: DXVK (D3D10/11)\n"
        } else {
            env["WINEDLLOVERRIDES"] = "d3d11,d3d10core,d3d12,d3d12core=n,b"
        }
        env["EOS_USE_ANTICHEATCLIENTNULL"] = "1"
        env["DOTNET_EnableWriteXorExecute"] = "0"

        // In-game achievements: for Steam games, swap in gbe_fork so the game runs
        // thinking Steam is present and records unlocks locally. After it exits we
        // push those unlocks to the real profile via the relay (see syncAchievements).
        let achievementsGame: Game? = (game.source == .steam && GBEManager.isInstalled) ? game : nil

        let launchArgs = [exe] + GameSettingsStore.tokenize(GameSettingsStore.customArgs(for: game.id))
        let launchCwd = URL(fileURLWithPath: exe).deletingLastPathComponent()
        let onExit: (() -> Void)? = achievementsGame.map { g in { [weak self] in self?.syncAchievements(for: g) } }

        let start: ([String: String]) -> Void = { [weak self] finalEnv in
            guard let self else { return }
            MistEnv.killWineserver()
            self.runProcess(path: MistEnv.wineBinary.path, arguments: launchArgs, env: finalEnv,
                            cwd: launchCwd, onExit: onExit)
            self.startDialogKiller()
        }

        guard let g = achievementsGame else { start(env); return }

        // Deploy the emulator AND fetch/write the achievement schema BEFORE the game
        // process starts — gbe_fork reads steam_settings/achievements.json once at
        // init, so the schema must already be on disk or the game's achievement
        // calls that session are silently dropped.
        let token = session
        Task { @MainActor in
            guard self.session == token else { return }
            var gameEnv = env
            do {
                try GBEManager.deploy(gameDir: g.installDir, appid: g.id)
                gameEnv["SteamAppId"] = g.id
                gameEnv["SteamGameId"] = g.id
                self.outputLog += "Achievements: preparing the Steam emulator (appid \(g.id))…\n"
                await GBEManager.installSchema(gameDir: g.installDir, appid: g.id)
                self.outputLog += "Achievements: running through the Steam emulator.\n\n"
            } catch {
                self.outputLog += "Achievements: emulator setup skipped (\(error.localizedDescription)).\n\n"
            }
            guard self.session == token else { return }
            start(gameEnv)
        }
    }

    // After a Steam game (run through gbe_fork) exits, push any achievements it
    // recorded locally to the real profile via the relay. Best-effort + async.
    private func syncAchievements(for game: Game) {
        let token = session
        Task { @MainActor in
            let unlocked = GBEManager.locallyUnlocked(gameDir: game.installDir, appid: game.id)
            guard !unlocked.isEmpty else { return }
            self.appendLog("\nSyncing \(unlocked.count) achievement(s) to your Steam profile…\n", session: token)
            for apiname in unlocked {
                let ok = (try? await RelayManager.unlock(appid: game.id, apiname: apiname)) ?? false
                self.appendLog(ok ? "  ✓ \(apiname)\n" : "  ✗ \(apiname) (couldn't sync)\n", session: token)
            }
        }
    }

    private func appendLog(_ text: String, session token: Int) {
        guard session == token else { return }
        outputLog += text
    }

    // Launch via Apple's Game Porting Toolkit (D3DMetal) in a dedicated prefix, so
    // GPTK's Wine never reconfigures the bundled CX prefix. The Steam/Epic libraries
    // are symlinked in, keeping the same C:\ paths without re-downloading games.
    private func launchGameGPTK(_ game: Game) {
        let fm = FileManager.default
        guard let provider = D3DMetalProvider.detect() else {
            fail("D3DMetal isn't available. Install Game Porting Toolkit or CrossOver.")
            return
        }
        // Dedicated prefix per provider, so its (different) Wine never reconfigures
        // the bundled engine's main prefix. The game libraries are symlinked in,
        // keeping the same C:\ paths without re-downloading anything.
        let d3dPrefix = URL(fileURLWithPath: MistEnv.winePrefix.path + provider.prefixSuffix)

        var env = ProcessInfo.processInfo.environment
        env["WINEPREFIX"] = d3dPrefix.path
        env["WINEARCH"] = "win64"
        if env["WINEDEBUG"] == nil { env["WINEDEBUG"] = "-all" }
        env["WINEMSYNC"] = "1"
        env["WINEESYNC"] = "1"
        // Builtin DirectX DLLs so D3DMetal (from the provider's WINEDLLPATH) renders.
        env["WINEDLLOVERRIDES"] = "d3d9,d3d10,d3d10core,d3d11,d3d12,d3d12core,dxgi=b"
        env["EOS_USE_ANTICHEATCLIENTNULL"] = "1"
        env["PATH"] = "\((provider.wineBin as NSString).deletingLastPathComponent):/usr/bin:/bin"
        for (k, v) in provider.extraEnv { env[k] = v }   // provider wiring wins

        if !fm.fileExists(atPath: d3dPrefix.appendingPathComponent("system.reg").path) {
            outputLog += "Setting up dedicated \(provider.name) prefix (one-time)…\n"
            try? fm.createDirectory(at: d3dPrefix, withIntermediateDirectories: true)
            MistEnv.run(URL(fileURLWithPath: provider.wineBin), ["wineboot", "--init"], env: env)
            MistEnv.run(URL(fileURLWithPath: provider.wineserverBin), ["-w"], env: env)
        }
        let sharedC = MistEnv.winePrefix.appendingPathComponent("drive_c")
        let d3dC = d3dPrefix.appendingPathComponent("drive_c")
        let steamSrc = sharedC.appendingPathComponent("Program Files (x86)/Steam")
        if fm.fileExists(atPath: steamSrc.path) {
            let pfDir = d3dC.appendingPathComponent("Program Files (x86)")
            try? fm.createDirectory(at: pfDir, withIntermediateDirectories: true)
            let link = pfDir.appendingPathComponent("Steam")
            if !fm.fileExists(atPath: link.path) {
                try? fm.createSymbolicLink(at: link, withDestinationURL: steamSrc)
            }
        }
        let epicSrc = sharedC.appendingPathComponent("Epic Games")
        if fm.fileExists(atPath: epicSrc.path) {
            let link = d3dC.appendingPathComponent("Epic Games")
            if !fm.fileExists(atPath: link.path) {
                try? fm.createSymbolicLink(at: link, withDestinationURL: epicSrc)
            }
        }

        guard let exe = findMainExe(in: game.installDir) else {
            outputLog += "Install folder: \(game.installDir)\n"
            fail("Couldn't find the game's executable.")
            return
        }
        outputLog += "Exe: \(exe)\nRenderer: D3DMetal (\(provider.name))\n\n"
        let args = [exe] + GameSettingsStore.tokenize(GameSettingsStore.customArgs(for: game.id))
        runProcess(path: provider.wineBin, arguments: args, env: env,
                   cwd: URL(fileURLWithPath: exe).deletingLastPathComponent())
        startDialogKiller()
    }

    // Pick the most likely main game .exe under a directory (port of mist_main_exe):
    // skip helper/installer/anti-cheat exes; prefer an exe named like its folder,
    // else the largest remaining exe.
    private func findMainExe(in root: String, maxDepth: Int = 4) -> String? {
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: root)
        let rootName = rootURL.lastPathComponent.lowercased()
        let skip = ["start_protected_game", "easyanticheat", "crashhandler", "crashreport",
                    "setup", "unins", "redist", "touchup", "notification", "be_service",
                    "beservice", "epicgameslauncher", "dxsetup", "vcredist", "helper"]
        var best: (path: String, size: Int64)? = nil
        var nameMatch: String? = nil
        guard let en = fm.enumerator(at: rootURL, includingPropertiesForKeys: [.fileSizeKey],
                                     options: [.skipsHiddenFiles]) else { return nil }
        for case let url as URL in en {
            let depth = url.pathComponents.count - rootURL.pathComponents.count
            if depth > maxDepth {
                en.skipDescendants()
                continue
            }
            guard url.pathExtension.lowercased() == "exe" else { continue }
            let base = url.lastPathComponent.lowercased()
            if skip.contains(where: { base.contains($0) }) { continue }
            let stem = String(base.dropLast(4))
            let parent = url.deletingLastPathComponent().lastPathComponent.lowercased()
            if stem == parent || stem == rootName { nameMatch = url.path }
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            if best == nil || size > best!.size { best = (url.path, size) }
        }
        return nameMatch ?? best?.path
    }

    // Wine surfaces crashes in background processes as winedbg dialog boxes that
    // block the UI without offering anything useful — kill them quietly. This needs
    // no special permissions (pkill, not UI automation), unlike the old Steam-error-
    // popup auto-dismissal this replaced, which needed Accessibility and only existed
    // because Mist used to run the real Steam client under Wine for login/launching.
    private func startDialogKiller() {
        dialogKillerTimer?.invalidate()
        dialogKillerTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self, self.isRunning else {
                self?.dialogKillerTimer?.invalidate()
                self?.dialogKillerTimer = nil
                return
            }
            DispatchQueue.global(qos: .background).async {
                MistEnv.run(URL(fileURLWithPath: "/usr/bin/pkill"), ["-f", "winedbg"])
            }
        }
    }

    // waitForWineserverAfter: Steam's bootstrapper downloads an update, re-execs
    // itself as a new process under the same wineserver, and the original process
    // exits — normal behavior, not a crash. When set, the initial process's exit
    // isn't treated as "ended"; instead we block on `wineserver -w` so the UI stays
    // "Running" through the self-relaunch and only shows "ended" once Steam (and
    // everything it spawned) actually quits.
    private func runProcess(path: String, arguments: [String],
                            env: [String: String], cwd: URL? = nil,
                            waitForWineserverAfter: Bool = false,
                            onExit: (() -> Void)? = nil) {
        let token = session
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments
        proc.environment = env
        if let cwd = cwd { proc.currentDirectoryURL = cwd }

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let logHandler: (FileHandle) -> Void = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async {
                self?.outputLog += text
                if let log = self?.outputLog, log.count > 50000 {
                    self?.outputLog = String(log.suffix(30000))
                }
            }
        }
        outPipe.fileHandleForReading.readabilityHandler = logHandler
        errPipe.fileHandleForReading.readabilityHandler = logHandler

        proc.terminationHandler = { [weak self] p in
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil

            let finish = {
                DispatchQueue.main.async {
                    guard let self else { return }
                    if self.session == token {
                        self.outputLog += "\n[Process exited with code \(p.terminationStatus)]\n"
                        self.phase = .ended
                        self.endedAt = Date()
                        // currentGame is kept so the running view can show a session
                        // summary; it's replaced on the next launch.
                        self.dialogKillerTimer?.invalidate()
                        self.dialogKillerTimer = nil
                    }
                    onExit?()
                }
            }
            if waitForWineserverAfter {
                DispatchQueue.global(qos: .userInitiated).async {
                    MistEnv.waitWineserver()
                    finish()
                }
            } else {
                finish()
            }
        }

        do {
            try proc.run()
            process = proc
            launchedAt = Date()
            endedAt = nil
            phase = .running
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            fail("Couldn't start: \(error.localizedDescription)")
        }
    }

    func stop() {
        pendingLaunch = nil
        switch phase {
        case .preparing:
            session += 1
            phase = .idle
        case .running:
            process?.terminate()
            DispatchQueue.global().async { MistEnv.killWineserver() }
        case .idle, .failed, .ended:
            break
        }
    }

    // MARK: - Epic Games via Legendary

    @Published var epicLoggedIn = false
    @Published var epicUsername: String = ""
    @Published var epicLoginInProgress = false
    @Published var epicUninstalling = false

    @Published var epicLoginError: String = ""

    func checkEpicLogin() {
        // legendary isn't bundled — if it's missing, Process.run() fails silently
        // (try?) and reading the pipe afterward hangs forever (nothing ever closes
        // the write end). Bail out before that read instead.
        guard FileManager.default.isExecutableFile(atPath: legendaryPath) else {
            epicLoggedIn = false
            epicUsername = ""
            return
        }
        DispatchQueue.global().async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: legendaryPath)
            proc.arguments = ["status"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            try? proc.run()
            let outData = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let output = String(data: outData, encoding: .utf8) ?? ""

            DispatchQueue.main.async {
                // Legendary outputs "Epic account: <username>" when logged in
                if output.contains("Epic account:") && !output.contains("<not logged in>") {
                    self?.epicLoggedIn = true
                    // Extract username from "Epic account: MellowLove_"
                    for line in output.split(separator: "\n") {
                        let l = String(line)
                        if l.contains("Epic account:") {
                            let parts = l.split(separator: ":", maxSplits: 1)
                            if parts.count >= 2 {
                                self?.epicUsername = parts[1].trimmingCharacters(in: .whitespaces)
                            }
                            break
                        }
                    }
                } else {
                    self?.epicLoggedIn = false
                    self?.epicUsername = ""
                }
            }
        }
    }

    func epicOpenLoginPage() {
        let url = URL(string: "https://legendary.gl/epiclogin")!
        NSWorkspace.shared.open(url)
    }

    func epicLogOut() {
        guard FileManager.default.isExecutableFile(atPath: legendaryPath) else { return }
        DispatchQueue.global().async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: legendaryPath)
            proc.arguments = ["auth", "--delete"]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
            proc.waitUntilExit()
            DispatchQueue.main.async {
                self?.checkEpicLogin()
                self?.library.scan()
            }
        }
    }

    func epicLoginWithCode(_ input: String) {
        epicLoginInProgress = true
        epicLoginError = ""

        // Extract authorizationCode from JSON if user pasted the whole thing
        var code = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if code.hasPrefix("{") {
            // Parse JSON to extract authorizationCode
            if let data = code.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let authCode = json["authorizationCode"] as? String {
                code = authCode
            }
        }
        // Strip any surrounding quotes
        code = code.trimmingCharacters(in: CharacterSet(charactersIn: "\""))

        guard !code.isEmpty, code != "null" else {
            epicLoginInProgress = false
            epicLoginError = "No authorization code found. Make sure you're copying the authorizationCode value."
            return
        }

        guard FileManager.default.isExecutableFile(atPath: legendaryPath) else {
            epicLoginInProgress = false
            epicLoginError = "legendary (Epic Games CLI) isn't installed."
            return
        }

        DispatchQueue.global().async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: legendaryPath)
            proc.arguments = ["auth", "--code", code]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe

            try? proc.run()
            proc.waitUntilExit()

            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let output = String(data: data, encoding: .utf8) ?? ""

            DispatchQueue.main.async {
                self?.epicLoginInProgress = false
                if proc.terminationStatus == 0 {
                    self?.checkEpicLogin()
                    self?.library.scan()
                } else {
                    self?.epicLoginError = "Login failed: \(output.prefix(200))"
                    self?.checkEpicLogin()
                }
            }
        }
    }

    func epicUninstall(appName: String) {
        guard FileManager.default.isExecutableFile(atPath: legendaryPath) else { return }
        epicUninstalling = true
        DispatchQueue.global().async { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: legendaryPath)
            proc.arguments = ["uninstall", appName, "-y"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe
            try? proc.run()
            // Drain before waiting — legendary's uninstall output is small but this
            // avoids the same pipe-buffer deadlock class as every other subprocess call.
            _ = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            DispatchQueue.main.async {
                self?.epicUninstalling = false
                self?.library.scan()
            }
        }
    }
}

// MARK: - Epic Login via Local HTTP Server
//
// Opens the login page in the system browser (Safari/Chrome) which passes
// Cloudflare checks. A tiny local HTTP server captures the redirect and
// extracts the authorization code automatically.

import Network

class EpicAuthServer {
    private var listener: NWListener?
    private var port: UInt16 = 0
    var onAuthCode: ((String) -> Void)?
    var onPageBody: ((String) -> Void)?

    func start() -> UInt16 {
        // Pick a random available port
        let params = NWParameters.tcp
        listener = try? NWListener(using: params, on: .any)

        listener?.stateUpdateHandler = { state in
            if case .ready = state, let p = self.listener?.port?.rawValue {
                self.port = p
            }
        }

        listener?.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(connection)
        }

        listener?.start(queue: DispatchQueue.global())

        // Wait briefly for port assignment
        Thread.sleep(forTimeInterval: 0.2)
        if let p = listener?.port?.rawValue {
            port = p
        }
        return port
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: DispatchQueue.global())

        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
            guard let data = data, let request = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }

            // Parse the HTTP request for the auth code
            var authCode: String? = nil

            // Check if this is a POST with JSON body containing authorizationCode
            if request.contains("authorizationCode") {
                if let bodyStart = request.range(of: "\r\n\r\n") {
                    let body = String(request[bodyStart.upperBound...])
                    if let jsonData = body.data(using: .utf8),
                       let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
                       let code = json["authorizationCode"] as? String {
                        authCode = code
                    }
                }
            }

            // Check URL query params for code=
            if authCode == nil, let firstLine = request.split(separator: "\r\n").first {
                let parts = firstLine.split(separator: " ")
                if parts.count >= 2 {
                    let path = String(parts[1])
                    if let components = URLComponents(string: path),
                       let code = components.queryItems?.first(where: { $0.name == "code" })?.value {
                        authCode = code
                    }
                }
            }

            // Check for the JSON body that Epic returns (the page body forwarded by JS)
            if authCode == nil, let firstLine = request.split(separator: "\r\n").first,
               String(firstLine).contains("/callback") {
                // Extract body from POST
                if let bodyStart = request.range(of: "\r\n\r\n") {
                    let body = String(request[bodyStart.upperBound...])
                    // URL-decode the body parameter
                    if body.contains("body=") {
                        let bodyParam = body.replacingOccurrences(of: "body=", with: "")
                            .removingPercentEncoding ?? body
                        if let jsonData = bodyParam.data(using: .utf8),
                           let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
                           let code = json["authorizationCode"] as? String,
                           code != "<null>", !code.isEmpty {
                            authCode = code
                        }
                    }
                }
            }

            // Send response
            let responseBody: String
            if authCode != nil {
                responseBody = """
                <html><body style="font-family:-apple-system,sans-serif;display:flex;justify-content:center;align-items:center;height:100vh;margin:0;background:#1a1a2e;color:white;">
                <div style="text-align:center">
                <h1 style="font-size:48px">&#127815;</h1>
                <h2>Logged in to Mist!</h2>
                <p style="color:#888">You can close this tab and return to the app.</p>
                </div></body></html>
                """
            } else {
                responseBody = """
                <html><body style="font-family:-apple-system,sans-serif;display:flex;justify-content:center;align-items:center;height:100vh;margin:0;background:#1a1a2e;color:white;">
                <div style="text-align:center">
                <h2>Waiting for login...</h2>
                <p style="color:#888">Complete the login on Epic's page.</p>
                </div></body></html>
                """
            }

            let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\nAccess-Control-Allow-Origin: *\r\n\r\n\(responseBody)"
            connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
                connection.cancel()
            })

            if let code = authCode {
                DispatchQueue.main.async {
                    self?.onAuthCode?(code)
                }
            }
        }
    }
}

// Monitors the Epic redirect page in the system browser by polling
// a known URL pattern, since we can't inject JS into Safari.
// Instead, we use a smarter approach: open the login URL with a redirect
// that includes our localhost callback, so the browser comes back to us.

class EpicAuthFlow: ObservableObject {
    @Published var isActive = false
    @Published var serverPort: UInt16 = 0

    private var server = EpicAuthServer()
    var onAuthCode: ((String) -> Void)?

    func start() {
        isActive = true

        server.onAuthCode = { [weak self] code in
            DispatchQueue.main.async {
                self?.isActive = false
                self?.server.stop()
                self?.onAuthCode?(code)
            }
        }

        serverPort = server.start()

        // Open Epic login in system browser
        // After login, Epic redirects to their API which returns JSON with the auth code.
        // We open the legendary.gl/epiclogin URL which handles the redirect properly.
        let url = URL(string: "https://legendary.gl/epiclogin")!
        NSWorkspace.shared.open(url)
    }

    func stop() {
        isActive = false
        server.stop()
    }
}

// MARK: - Gamepad navigation
//
// Basic controller support: D-pad/left stick moves a linear focus cursor
// through whatever grid is on screen (not full 2-D spatial navigation — that
// needs column-count awareness the adaptive grid doesn't expose), shoulder
// buttons switch sidebar sections, A activates, B backs out of the game
// detail sheet. Debounced so a held direction doesn't fire every poll tick.
final class GamepadNavigator: ObservableObject {
    @Published private(set) var isConnected = false

    // (dx, dy): each -1/0/1. Left/right move a column, up/down move a row — the
    // consumer decides what "a row" means (it knows the actual column count).
    var onMove: ((Int, Int) -> Void)?
    var onActivate: (() -> Void)?
    var onBack: (() -> Void)?
    var onCycleSection: ((Int) -> Void)?

    private var observers: [NSObjectProtocol] = []
    private var lastFired: [String: Date] = [:]
    private let debounceInterval: TimeInterval = 0.22

    init() {
        observers.append(NotificationCenter.default.addObserver(
            forName: .GCControllerDidConnect, object: nil, queue: .main
        ) { [weak self] note in
            guard let controller = note.object as? GCController else { return }
            self?.configure(controller)
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: .GCControllerDidDisconnect, object: nil, queue: .main
        ) { [weak self] _ in
            self?.isConnected = GCController.controllers().contains { $0.extendedGamepad != nil }
        })
        GCController.controllers().forEach(configure)
    }

    private func configure(_ controller: GCController) {
        guard let gamepad = controller.extendedGamepad else { return }
        isConnected = true
        gamepad.valueChangedHandler = { [weak self] pad, _ in
            guard let self else { return }
            let dpadX = pad.dpad.xAxis.value, dpadY = pad.dpad.yAxis.value
            let stickX = pad.leftThumbstick.xAxis.value, stickY = pad.leftThumbstick.yAxis.value
            self.handleDirectional(x: dpadX != 0 ? dpadX : stickX, y: dpadY != 0 ? dpadY : stickY)
            if pad.buttonA.isPressed { self.fire("A") { self.onActivate?() } }
            if pad.buttonB.isPressed { self.fire("B") { self.onBack?() } }
            if pad.leftShoulder.isPressed { self.fire("L1") { self.onCycleSection?(-1) } }
            if pad.rightShoulder.isPressed { self.fire("R1") { self.onCycleSection?(1) } }
        }
    }

    private func handleDirectional(x: Float, y: Float) {
        let threshold: Float = 0.5
        if abs(x) > abs(y) {
            if x > threshold { fire("right") { self.onMove?(1, 0) } }
            else if x < -threshold { fire("left") { self.onMove?(-1, 0) } }
        } else {
            // GCController convention: +y is up, -y is down.
            if y > threshold { fire("up") { self.onMove?(0, -1) } }
            else if y < -threshold { fire("down") { self.onMove?(0, 1) } }
        }
    }

    private func fire(_ key: String, _ action: () -> Void) {
        let now = Date()
        if let last = lastFired[key], now.timeIntervalSince(last) < debounceInterval { return }
        lastFired[key] = now
        action()
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
}

// MARK: - In-app updater
//
// Checks GitHub Releases for a newer version and, on request, downloads the
// release's Mist.zip and swaps the running .app in place. Mist is ad-hoc signed
// and unsandboxed, so a small detached shell helper (waits for us to quit, moves
// the new bundle over the old, relaunches) is enough — no Sparkle, no privileged
// helper. Auto-check is opt-in and stored in UserDefaults.
// Delegate-based download so progress comes straight from the OS (didWriteData
// per chunk) instead of a manual byte-by-byte read loop.
private final class UpdateDownloader: NSObject, URLSessionDownloadDelegate {
    private var continuation: CheckedContinuation<Void, Error>?
    private var destination: URL!
    private let onProgress: (Double) -> Void
    private var session: URLSession!

    init(onProgress: @escaping (Double) -> Void) {
        self.onProgress = onProgress
        super.init()
        session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    }

    func download(_ url: URL, to destination: URL) async throws {
        self.destination = destination
        try await withCheckedThrowingContinuation { cont in
            self.continuation = cont
            session.downloadTask(with: url).resume()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                     didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                     totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                     didFinishDownloadingTo location: URL) {
        // Foundation deletes `location` as soon as this method returns, so the
        // move to our own destination has to happen synchronously, right here.
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            continuation?.resume()
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }
}

@MainActor
final class UpdateManager: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, notes: String, zipURL: URL)
        case downloading(Double)
        case readyToRelaunch
        case failed(String)
    }

    @Published var state: State = .idle
    @Published var autoCheck: Bool {
        didSet { UserDefaults.standard.set(autoCheck, forKey: "autoCheckUpdates") }
    }

    static let repo = "98przem/mist"
    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    init() {
        // Default on: most users want updates. Stored so they can opt out.
        if UserDefaults.standard.object(forKey: "autoCheckUpdates") == nil {
            UserDefaults.standard.set(true, forKey: "autoCheckUpdates")
        }
        autoCheck = UserDefaults.standard.bool(forKey: "autoCheckUpdates")
    }

    private struct Release: Decodable {
        let tag_name: String
        let body: String?
        let assets: [Asset]
        struct Asset: Decodable { let name: String; let browser_download_url: String }
    }

    func checkOnLaunchIfEnabled() {
        guard autoCheck else { return }
        Task { await check(userInitiated: false) }
    }

    func check(userInitiated: Bool) async {
        if case .downloading = state { return }
        state = .checking
        guard let url = URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest") else { return }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                throw NSError(domain: "update", code: (resp as? HTTPURLResponse)?.statusCode ?? 0)
            }
            let release = try JSONDecoder().decode(Release.self, from: data)
            let latest = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
            guard Self.isNewer(latest, than: currentVersion),
                  let zip = release.assets.first(where: { $0.name.hasSuffix(".zip") }),
                  let zipURL = URL(string: zip.browser_download_url) else {
                state = .upToDate
                return
            }
            state = .available(version: latest, notes: release.body ?? "", zipURL: zipURL)
        } catch {
            // A silent auto-check that fails shouldn't nag; only a manual check reports.
            state = userInitiated ? .failed("Couldn't check for updates: \(error.localizedDescription)") : .idle
        }
    }

    // Numeric, dot-separated comparison (e.g. 0.10.0 > 0.9.0). Non-numeric parts
    // are treated as 0 so a malformed tag never claims to be newer.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.split(separator: ".").map { Int($0) ?? 0 } }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    func downloadAndInstall(version: String, zipURL: URL) {
        state = .downloading(0)
        Task {
            do {
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("mist-update-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
                let zipDest = tmp.appendingPathComponent("Mist.zip")

                // A real URLSessionDownloadTask, not a hand-rolled byte loop: the
                // previous version iterated `URLSession.bytes(from:)` one UInt8 at a
                // time (`for try await byte in bytes`), which suspends and resumes
                // Swift concurrency once per byte — for a multi-tens-of-MB zip that's
                // tens of millions of suspensions, slow enough to look hung and to
                // blow past any reasonable timeout. The download task hands buffering
                // to the OS and only calls back per chunk.
                let downloader = UpdateDownloader { [weak self] progress in
                    Task { @MainActor in self?.state = .downloading(progress) }
                }
                try await downloader.download(zipURL, to: zipDest)

                // Unzip and locate the new Mist.app.
                try Self.run("/usr/bin/ditto", ["-xk", zipDest.path, tmp.path])
                let newApp = tmp.appendingPathComponent("Mist.app")
                guard FileManager.default.fileExists(atPath: newApp.path) else {
                    throw NSError(domain: "update", code: -1,
                                  userInfo: [NSLocalizedDescriptionKey: "Downloaded archive had no Mist.app"])
                }

                let currentApp = Bundle.main.bundleURL
                try Self.spawnSwapAndRelaunch(newApp: newApp, currentApp: currentApp)
                await MainActor.run { self.state = .readyToRelaunch }
                // Give the helper a beat to start waiting on our PID, then quit.
                try? await Task.sleep(nanoseconds: 500_000_000)
                await MainActor.run { NSApp.terminate(nil) }
            } catch {
                await MainActor.run { self.state = .failed("Update failed: \(error.localizedDescription)") }
            }
        }
    }

    @discardableResult
    private static func run(_ launch: String, _ args: [String]) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launch)
        p.arguments = args
        try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 {
            throw NSError(domain: "update", code: Int(p.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "\(launch) exited \(p.terminationStatus)"])
        }
        return p.terminationStatus
    }

    // A detached shell that waits for this process to exit, replaces the old
    // bundle with the new one, and relaunches. Runs via `nohup … &` so it
    // outlives us. We can't overwrite our own running bundle, hence the helper.
    private static func spawnSwapAndRelaunch(newApp: URL, currentApp: URL) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        rm -rf \(shq(currentApp.path))
        /bin/mv \(shq(newApp.path)) \(shq(currentApp.path))
        xattr -dr com.apple.quarantine \(shq(currentApp.path)) 2>/dev/null
        /usr/bin/open \(shq(currentApp.path))
        """
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mist-update-\(pid).sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "nohup /bin/bash \(shq(scriptURL.path)) >/dev/null 2>&1 &"]
        try p.run()
    }

    // Minimal shell single-quote escaping for paths we embed in the helper script.
    private static func shq(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
