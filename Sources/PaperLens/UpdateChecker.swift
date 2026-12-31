import AppKit
import PaperLensCore

/// Looks at the latest GitHub release and, when it is newer than this app, updates in place:
/// downloads the DMG, checks the app inside, swaps it for the running bundle and reopens.
/// With "Update automatically" nothing is asked: the new version is fetched while the app runs and put in place when it quits.
/// The repository is public: nothing is signed in and no token is read.
@MainActor
enum UpdateChecker {
    static let repository = "ddoch11/PaperLens"
    static let downloadURL = URL(string: "https://github.com/\(repository)/releases/latest/download/PaperLens.dmg")!
    private static let skippedKey = "paperlens.skippedVersion"
    private static let lastCheckKey = "paperlens.lastUpdateCheck"
    /// Version that is being put in place: said once, when it runs.
    private static let installingKey = "paperlens.installingVersion"
    private static var defaults: UserDefaults { AppSettings.defaults }

    struct Release { var version: String; var notes: String; var page: URL?; var asset: URL? }

    enum UpdateError: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    /// Version of the running app ("2.0.0"); nil when run as a bare executable.
    static var currentVersion: String? {
        if let forced = ProcessInfo.processInfo.environment["PAPERLENS_VERSION"], !forced.isEmpty { return forced }
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    /// "2.0.2 (빌드 3)" for the menu and the settings window.
    static var versionLabel: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return (currentVersion ?? L("development build")) + (build.map { L(" (build \($0))") } ?? "")
    }

    /// "v2.1.0" > "2.0.9": compares the numeric parts.
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) } }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// At launch. While updates install by themselves, also from time to time as the app stays open.
    static func start() {
        if let version = defaults.string(forKey: installingKey) {
            defaults.removeObject(forKey: installingKey)
            if version == currentVersion { AppStore.shared.flash(L("PaperLens is now version \(version)")) }
        }
        Task {
            await clearLeftovers()
            await pickUpWaiting()
            checkIfDue()
        }
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in MainActor.assumeIsolated { if automatic { checkIfDue() } } }
    }

    /// At most once every 12 hours, and silent unless there is something new.
    private static func checkIfDue() {
        guard currentVersion != nil else { return }
        let forced = ProcessInfo.processInfo.environment["PAPERLENS_VERSION"] != nil
        if !forced, let last = defaults.object(forKey: lastCheckKey) as? Date, Date().timeIntervalSince(last) < 12 * 3600 { return }
        check(userInitiated: false)
    }

    static func check(userInitiated: Bool) {
        guard let current = currentVersion else {
            if userInitiated { inform(L("Version unknown"), L("Updates can be checked only when PaperLens runs as an app.")) }
            return
        }
        guard !installing else { progressWindow?.makeKeyAndOrderFront(nil); return }
        Task {
            let release = await latestRelease()
            guard let release else {
                NSLog("PaperLens update check: no release info (current %@)", current)
                if userInitiated {
                    inform(L("Couldn't check for updates"), L("Couldn't reach GitHub. Check your internet connection and try again in a while."))
                }
                return
            }
            defaults.set(Date(), forKey: lastCheckKey)
            let newer = isNewer(release.version, than: current)
            NSLog("PaperLens update check: current %@, latest %@, newer %@", current, release.version, newer ? "yes" : "no")
            guard newer else {
                if userInitiated { inform(L("You have the latest version"), L("Installed: PaperLens \(versionLabel)\nLatest on GitHub: \(release.version)")) }
                return
            }
            if !userInitiated, defaults.string(forKey: skippedKey) == release.version { return }
            if ProcessInfo.processInfo.environment["PAPERLENS_UPDATE_DRYRUN"] == "1" { return }
            // PAPERLENS_UPDATE_AUTO=1: install without asking (tests).
            if ProcessInfo.processInfo.environment["PAPERLENS_UPDATE_AUTO"] == "1" { install(release); return }
            // Where the app cannot be replaced the window says why.
            if !userInitiated, automatic, obstacle == nil { await prepare(release) } else { offer(release, current: current) }
        }
    }

    private static func offer(_ release: Release, current: String) {
        let alert = NSAlert()
        alert.messageText = L("PaperLens \(release.version) is available")
        let notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        alert.informativeText = L("You have version \(current).") + (notes.isEmpty ? "" : "\n\n" + String(notes.prefix(600)))
            + L("\n\n\"Update Now\" downloads the new version, replaces this app and opens it again. Your library and translations stay as they are.")
        alert.addButton(withTitle: L("Update Now"))
        alert.addButton(withTitle: L("Later"))
        alert.addButton(withTitle: L("Skip This Version"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: install(release)
        case .alertThirdButtonReturn: defaults.set(release.version, forKey: skippedKey)
        default: break
        }
    }

    // MARK: - Automatic updates

    /// A new version that is here and waits for the app to quit.
    struct Waiting: Equatable { var version: String; var app: URL }

    @MainActor
    final class State: ObservableObject {
        @Published fileprivate(set) var waiting: Waiting?
    }

    static let state = State()
    private static var automatic: Bool { AppStore.shared.settings.autoUpdate }
    private static var fetching = false
    /// The script that replaces the app has been started.
    private static var replacing = false
    /// A version that was asked for is on its way. One at a time: the first that is done quits the app.
    private static var installing = false

    /// Where the new version waits. Not a temporary folder: those are cleared after some days.
    private static var waitingRoom: URL {
        let name = ProcessInfo.processInfo.environment["PAPERLENS_DEFAULTS_SUITE"].flatMap { $0.isEmpty ? nil : $0 } ?? Bundle.main.bundleIdentifier ?? "PaperLens"
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(name + ".update", isDirectory: true)
    }

    /// Where a version that was asked for is fetched to. PAPERLENS_UPDATE_FOLDER: somewhere else (tests).
    private static var workFolder: URL {
        ProcessInfo.processInfo.environment["PAPERLENS_UPDATE_FOLDER"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    }

    /// Up to 0.0.10 an update could leave its image open: the app was quit meanwhile, by hand or by a second update. macOS
    /// then takes the app for one that is not done yet and keeps it in the Dock, with the icon it had at the time.
    /// Another copy of the app may be fetching a version right now: nothing younger than an hour is touched.
    private static func clearLeftovers() async {
        let folders = (try? FileManager.default.contentsOfDirectory(at: workFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var found = false
        for work in folders where work.lastPathComponent.hasPrefix("PaperLensUpdate-") {
            guard let date = try? work.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date < Date(timeIntervalSinceNow: -3600) else { continue }
            if await discard(work) { found = true }
        }
        guard found else { return }
        NSLog("PaperLens update: closed an image that an earlier one had left open")
        // The Dock took the old icon for this run, too.
        NSApp.applicationIconImage = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    }

    /// Removes a work folder. Answers whether an image was still open in it.
    @discardableResult
    private static func discard(_ work: URL) async -> Bool {
        let mount = work.appendingPathComponent("mount", isDirectory: true)
        let open = FileManager.default.fileExists(atPath: mount.appendingPathComponent("PaperLens.app").path)
        if open { _ = try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-force"], "") }
        try? FileManager.default.removeItem(at: work)
        return open
    }

    /// The person switched it on or off.
    static func automaticChanged() {
        if automatic { check(userInitiated: false) } else { state.waiting = nil; try? FileManager.default.removeItem(at: waitingRoom) }
    }

    private static func prepare(_ release: Release) async {
        guard !fetching, state.waiting?.version != release.version else { return }
        fetching = true
        defer { fetching = false }
        do {
            let app = try await stage(release, in: waitingRoom)
            guard automatic else { return automaticChanged() }
            state.waiting = Waiting(version: release.version, app: app)
            NSLog("PaperLens update: %@ waits for the app to quit", release.version)
        } catch {
            NSLog("PaperLens update failed: %@", error.localizedDescription)
        }
    }

    /// A version fetched the last time, when the app did not quit in the ordinary way.
    private static func pickUpWaiting() async {
        let app = waitingRoom.appendingPathComponent("PaperLens.app", isDirectory: true)
        guard FileManager.default.fileExists(atPath: waitingRoom.path) else { return }
        guard automatic, let current = currentVersion, let version = version(of: app), isNewer(version, than: current),
              (try? await verify(app, version: version)) != nil else {
            await discard(waitingRoom)
            return
        }
        state.waiting = Waiting(version: version, app: app)
    }

    /// The app is quitting.
    static func installOnQuit() {
        guard automatic, !replacing, let waiting = state.waiting else { return }
        do { try swap(staged: waiting.app, version: waiting.version, relaunch: false) } catch { NSLog("PaperLens update failed: %@", error.localizedDescription) }
    }

    static func restartIntoWaiting() {
        guard let waiting = state.waiting else { return }
        install(Release(version: waiting.version, notes: "", page: nil, asset: nil))
    }

    // MARK: - In-place update

    private static var progressWindow: NSWindow?

    private static func showProgress(_ text: String) {
        if progressWindow == nil {
            let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 84), styleMask: [.titled], backing: .buffered, defer: false)
            w.title = L("PaperLens Update")
            let spinner = NSProgressIndicator(frame: NSRect(x: 20, y: 32, width: 20, height: 20))
            spinner.style = .spinning
            spinner.startAnimation(nil)
            let label = NSTextField(labelWithString: text)
            label.frame = NSRect(x: 52, y: 32, width: 270, height: 20)
            label.identifier = NSUserInterfaceItemIdentifier("label")
            w.contentView?.addSubview(spinner)
            w.contentView?.addSubview(label)
            w.center()
            w.isReleasedWhenClosed = false
            progressWindow = w
        }
        (progressWindow?.contentView?.subviews.first { $0.identifier?.rawValue == "label" } as? NSTextField)?.stringValue = text
        progressWindow?.makeKeyAndOrderFront(nil)
    }

    private static func install(_ release: Release) {
        guard !installing else { return }
        installing = true
        Task {
            defer { installing = false }
            do {
                var staged = state.waiting.flatMap { $0.version == release.version ? $0.app : nil }
                if staged == nil {
                    showProgress(L("Downloading the new version..."))
                    staged = try await stage(release, in: workFolder.appendingPathComponent("PaperLensUpdate-\(UUID().uuidString)", isDirectory: true))
                }
                showProgress(L("Replacing the app and opening it again..."))
                // PAPERLENS_UPDATE_NO_RELAUNCH=1: swap only (tests).
                try swap(staged: staged!, version: release.version, relaunch: ProcessInfo.processInfo.environment["PAPERLENS_UPDATE_NO_RELAUNCH"] != "1")
                NSLog("PaperLens update: swap scheduled, quitting")
                // A sheet or modal panel can hold up a normal quit; the swap script is already waiting.
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { exit(0) }
                NSApp.terminate(nil)
            } catch {
                progressWindow?.close()
                NSLog("PaperLens update failed: %@", error.localizedDescription)
                let alert = NSAlert()
                alert.messageText = L("Couldn't update")
                alert.informativeText = error.localizedDescription + L("\n\nYou can also download the DMG and install it yourself.")
                alert.addButton(withTitle: L("Get the DMG"))
                alert.addButton(withTitle: L("Close"))
                if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(downloadURL) }
            }
        }
    }

    /// Downloads the release DMG and copies a checked PaperLens.app out of it into the folder `work`. Returns the copy.
    private static func stage(_ release: Release, in work: URL) async throws -> URL {
        guard let asset = release.asset else { throw UpdateError.message(L("The release has no PaperLens.dmg.")) }
        let fm = FileManager.default
        await discard(work)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)

        var request = URLRequest(url: asset, timeoutInterval: 120)
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        let (downloaded, response) = try await URLSession.shared.download(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw UpdateError.message(L("Download failed (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0))."))
        }
        let dmg = work.appendingPathComponent("PaperLens.dmg")
        try fm.moveItem(at: downloaded, to: dmg)

        // One shell for all of it: when the app is quit meanwhile it goes on and closes the image. What the tools say goes to
        // a file: with nobody left to read it, hdiutil would end right after it opened the image.
        let staged = work.appendingPathComponent("PaperLens.app", isDirectory: true)
        let takeOut = """
        { /usr/bin/hdiutil attach "$1" -nobrowse -readonly -noautoopen -mountpoint "$2" && /usr/bin/ditto "$2/PaperLens.app" "$3"; } > "$4" 2>&1
        result=$?
        /usr/bin/hdiutil detach "$2" -force > /dev/null 2>&1
        [ $result = 0 ] || grep -v "is deprecated" "$4" >&2
        exit $result
        """
        try await run("/bin/sh", ["-c", takeOut, "sh", dmg.path, work.appendingPathComponent("mount").path, staged.path, work.appendingPathComponent("log.txt").path],
                      L("Couldn't take the app out of the DMG"))
        try? fm.removeItem(at: dmg)

        try await verify(staged, version: release.version)
        _ = try? await run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staged.path], "")
        return staged
    }

    private static func info(_ app: URL) -> NSDictionary? { NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) }
    private static func version(of app: URL) -> String? { info(app)?["CFBundleShortVersionString"] as? String }

    /// The copy must be this app, the announced version, and intact.
    private static func verify(_ app: URL, version: String) async throws {
        guard let id = info(app)?["CFBundleIdentifier"] as? String, id == (Bundle.main.bundleIdentifier ?? id), self.version(of: app) == version else {
            throw UpdateError.message(L("The downloaded app is not PaperLens \(version)."))
        }
        try await run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path], L("The downloaded app is not signed correctly"))
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String], _ failure: String) async throws -> String {
        let result = try await CLIRunner.run(executable: URL(fileURLWithPath: tool), arguments: arguments, timeout: 120)
        guard result.exitCode == 0 else {
            throw UpdateError.message(failure + ": " + result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        }
        return result.stdout
    }

    /// Why this app cannot be replaced where it is.
    private static var obstacle: UpdateError? {
        let target = Bundle.main.bundleURL, folder = target.deletingLastPathComponent().path
        if target.pathExtension != "app" { return .message(L("PaperLens is not running as an app.")) }
        if target.path.contains("/AppTranslocation/") { return .message(L("Move PaperLens to the Applications folder and open it again to update.")) }
        return FileManager.default.isWritableFile(atPath: folder) ? nil : .message(L("No permission to write to the folder \(folder)."))
    }

    /// Starts a small shell script that waits for this app to quit, puts the new bundle in its place
    /// (the old one comes back if that fails) and, with `relaunch`, opens it again.
    private static func swap(staged: URL, version: String, relaunch: Bool) throws {
        if let obstacle { throw obstacle }
        let work = staged.deletingLastPathComponent()
        let script = work.appendingPathComponent("swap.sh")
        // The new bundle is copied next to the old one first. The change itself is then two renames: even when the Mac
        // is shutting down there is no moment without an app.
        let body = """
        #!/bin/sh
        PID="$1"; TARGET="$2"; STAGED="$3"; RELAUNCH="$4"; WORK="$5"
        NEW="$(dirname "$TARGET")/.PaperLens-new.app"; OLD="$(dirname "$TARGET")/.PaperLens-old.app"
        cd /
        rm -rf "$NEW" "$OLD"
        /usr/bin/ditto "$STAGED" "$NEW" || { rm -rf "$NEW"; exit 1; }
        i=0
        while kill -0 "$PID" 2>/dev/null && [ $i -lt 150 ]; do sleep 0.2; i=$((i+1)); done
        # Opened again already, or still running: not under a running app. The new version waits for the next time.
        if ps -axo comm= | grep -qF "$TARGET/Contents/MacOS/"; then rm -rf "$NEW"; exit 0; fi
        mv "$TARGET" "$OLD" || { rm -rf "$NEW"; exit 1; }
        mv "$NEW" "$TARGET" || mv "$OLD" "$TARGET"
        rm -rf "$OLD" "$NEW"
        [ "$RELAUNCH" = "1" ] && /usr/bin/open "$TARGET"
        rm -rf "$WORK"
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundleURL.path, staged.path, relaunch ? "1" : "0", work.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        replacing = true
        defaults.set(version, forKey: installingKey)
    }

    private static func inform(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    private static func latestRelease() async -> Release? {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String else { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let assets = object["assets"] as? [[String: Any]] ?? []
        let asset = (assets.first { $0["name"] as? String == "PaperLens.dmg" }?["browser_download_url"] as? String).flatMap(URL.init(string:))
        return Release(version: version, notes: object["body"] as? String ?? "", page: (object["html_url"] as? String).flatMap(URL.init(string:)),
                       asset: asset)
    }
}
