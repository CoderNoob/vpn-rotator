import Foundation
import AppKit

struct UpdateRelease: Equatable {
    let version: String
    let tagName: String
    let title: String
    let notes: String
    let htmlURL: URL
    let zipURL: URL
    let zipName: String
    let checksumURL: URL?
}

enum UpdateError: LocalizedError {
    case notConfigured
    case noRelease
    case http(Int)
    case missingAsset
    case downloadFailed(String)
    case checksumMismatch
    case invalidBundle(String)
    case authorizationCancelled
    case installFailed(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "This build isn't connected to a GitHub repository yet. Set VPNUpdateRepository in Info.plist to owner/repo."
        case .noRelease:
            return "No published release was found on GitHub."
        case .http(let code):
            return "GitHub returned error \(code). Try again later."
        case .missingAsset:
            return "The latest GitHub release has no VPNRotator.zip download attached."
        case .downloadFailed(let message):
            return message
        case .checksumMismatch:
            return "The downloaded update did not match its SHA-256 checksum, so it was not installed."
        case .invalidBundle(let reason):
            return "The downloaded update could not be verified: \(reason)"
        case .authorizationCancelled:
            return "Administrator authorization was canceled, so the old app was not replaced."
        case .installFailed(let message):
            return message
        }
    }
}

private struct GitHubReleaseResponse: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: URL
    let draft: Bool?
    let prerelease: Bool?
    let assets: [GitHubAssetResponse]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name, body, draft, prerelease, assets
        case htmlURL = "html_url"
    }
}

private struct GitHubAssetResponse: Decodable {
    let name: String
    let browserDownloadURL: URL

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
    }
}

private struct UpdateProcessResult {
    let status: Int32
    let output: String
}

private final class ReleaseDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let destination: URL
    private let onProgress: (Double?) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?
    private var moveError: Error?

    init(destination: URL, onProgress: @escaping (Double?) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    func download(_ request: URLRequest) async throws -> URL {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 300
        let session = URLSession(configuration: config, delegate: self, delegateQueue: OperationQueue.main)
        self.session = session
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let task = session.downloadTask(with: request)
            task.resume()
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else {
            onProgress(nil)
            return
        }
        let fraction = min(1, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        onProgress(fraction)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: location, to: destination)
        } catch {
            moveError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let continuation = self.continuation
        self.continuation = nil
        session.finishTasksAndInvalidate()
        self.session = nil
        guard let continuation = continuation else { return }

        if let error = error {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                continuation.resume(throwing: UpdateError.downloadFailed("The update download was canceled."))
            } else {
                continuation.resume(throwing: UpdateError.downloadFailed(error.localizedDescription))
            }
            return
        }
        if let http = task.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            continuation.resume(throwing: UpdateError.downloadFailed("The update download failed (HTTP \(http.statusCode))."))
            return
        }
        if let moveError = moveError {
            continuation.resume(throwing: UpdateError.downloadFailed("Could not save the downloaded update: \(moveError.localizedDescription)"))
            return
        }
        continuation.resume(returning: destination)
    }
}

private func runUpdateProcess(_ path: String, _ args: [String], timeout: TimeInterval) -> UpdateProcessResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    process.environment = [
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "HOME": NSHomeDirectory(),
        "LANG": "en_US.UTF-8"
    ]
    process.standardInput = FileHandle.nullDevice
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe

    do {
        try process.run()
    } catch {
        return UpdateProcessResult(status: 127, output: error.localizedDescription)
    }

    let lock = NSLock()
    var finished = false
    let watchdog = DispatchWorkItem {
        lock.lock()
        let done = finished
        lock.unlock()
        if !done, process.isRunning { process.terminate() }
    }
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)

    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    lock.lock()
    finished = true
    lock.unlock()
    watchdog.cancel()

    return UpdateProcessResult(status: process.terminationStatus, output: String(data: data, encoding: .utf8) ?? "")
}

private func shellQuoted(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

private func appleScriptQuoted(_ value: String) -> String {
    value.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
}

private func sha256Hex(of fileURL: URL) throws -> String {
    let result = runUpdateProcess("/usr/bin/shasum", ["-a", "256", fileURL.path], timeout: 60)
    guard result.status == 0 else {
        throw UpdateError.installFailed("Could not verify the downloaded file.")
    }
    let hex = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
        .first.map(String.init) ?? ""
    guard hex.count == 64 else {
        throw UpdateError.installFailed("Could not read the downloaded file's SHA-256 checksum.")
    }
    return hex
}

private func firstSHA256Digest(in text: String) -> String? {
    guard let range = text.range(of: "[0-9a-fA-F]{64}", options: .regularExpression) else { return nil }
    return String(text[range])
}

private func findAppBundle(in directory: URL) -> URL? {
    let fm = FileManager.default
    if let entries = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
        if let app = entries.first(where: { $0.pathExtension.lowercased() == "app" }) {
            return app
        }
    }
    if let enumerator = fm.enumerator(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
        for case let url as URL in enumerator where url.pathExtension.lowercased() == "app" {
            return url
        }
    }
    return nil
}

@MainActor
final class UpdateManager: ObservableObject {
    static let shared = UpdateManager()

    @Published private(set) var activityText: String?
    @Published private(set) var isBusy = false

    private var autoTask: Task<Void, Never>?
    private var lastAutoCheck: Date?
    private let autoCheckInterval: TimeInterval = 6 * 3600

    private enum DefaultsKey {
        static let skippedVersion = "vpnrotator.update.skippedVersion"
        static let remindAfter = "vpnrotator.update.remindAfter"
    }

    // MARK: - Configuration

    static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"
    }

    /// "owner/repo" from Info.plist (or an environment override used for testing).
    static var repositorySlug: String? {
        let env = ProcessInfo.processInfo.environment["VPNROTATOR_UPDATE_REPO"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = (env?.isEmpty == false ? env : nil)
            ?? (Bundle.main.object(forInfoDictionaryKey: "VPNUpdateRepository") as? String)
            ?? ""
        let slug = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = slug.split(separator: "/")
        guard parts.count == 2, !slug.uppercased().contains("OWNER") else { return nil }
        return slug
    }

    private static var apiBase: String {
        let env = ProcessInfo.processInfo.environment["VPNROTATOR_UPDATE_API_BASE"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (env?.isEmpty == false ? env! : "https://api.github.com")
    }

    // MARK: - Version comparison

    static func normalizedVersionParts(_ raw: String) -> [Int] {
        var digits = ""
        var started = false
        for ch in raw {
            if ch.isNumber {
                digits.append(ch)
                started = true
            } else if ch == "." && started {
                digits.append(ch)
            } else if started {
                break
            }
        }
        return digits.split(separator: ".").map { Int($0) ?? 0 }
    }

    static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = normalizedVersionParts(lhs)
        let b = normalizedVersionParts(rhs)
        let count = max(a.count, b.count)
        for i in 0..<count {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x < y { return .orderedAscending }
            if x > y { return .orderedDescending }
        }
        return .orderedSame
    }

    // MARK: - Automatic checks

    func startAutomaticChecks() {
        guard autoTask == nil else { return }
        autoTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            while !Task.isCancelled {
                guard let self = self else { return }
                await self.checkForUpdates(userInitiated: false)
                try? await Task.sleep(nanoseconds: UInt64(6 * 3600 * 1_000_000_000))
            }
        }
    }

    // MARK: - Check

    func checkForUpdates(userInitiated: Bool = false) async {
        guard !isBusy else { return }
        guard let slug = Self.repositorySlug else {
            if userInitiated {
                presentMessage(
                    title: "Updates Not Configured",
                    message: "Set VPNUpdateRepository in Info.plist to your GitHub owner/repo, then publish a release with VPNRotator.zip attached.",
                    style: .warning
                )
            }
            return
        }
        if !userInitiated {
            if let last = lastAutoCheck, Date().timeIntervalSince(last) < autoCheckInterval { return }
        }
        lastAutoCheck = Date()
        isBusy = true
        activityText = "Checking for updates…"
        defer {
            isBusy = false
            activityText = nil
        }

        do {
            let release = try await fetchLatestRelease(slug: slug)
            let current = Self.currentVersion
            guard Self.compareVersions(release.version, current) == .orderedDescending else {
                if userInitiated {
                    presentMessage(
                        title: "You're Up to Date",
                        message: "VPN Rotator \(current) is the latest version.",
                        style: .success
                    )
                }
                return
            }

            if !userInitiated {
                let defaults = UserDefaults.standard
                if defaults.string(forKey: DefaultsKey.skippedVersion) == release.version { return }
                if let remind = defaults.object(forKey: DefaultsKey.remindAfter) as? Date, remind > Date() { return }
            }

            activityText = nil
            switch promptForUpdate(release, current: current) {
            case .yes:
                await downloadAndInstall(release)
            case .no:
                UserDefaults.standard.set(release.version, forKey: DefaultsKey.skippedVersion)
            case .later:
                UserDefaults.standard.set(Date().addingTimeInterval(24 * 3600), forKey: DefaultsKey.remindAfter)
            }
        } catch {
            if userInitiated {
                presentMessage(title: "Update Check Failed", message: error.localizedDescription, style: .error)
            }
        }
    }

    private func fetchLatestRelease(slug: String) async throws -> UpdateRelease {
        let base = Self.apiBase.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/repos/\(slug)/releases/latest") else {
            throw UpdateError.notConfigured
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("VPNRotator/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.downloadFailed("GitHub did not respond.")
        }
        if http.statusCode == 404 { throw UpdateError.noRelease }
        guard (200..<300).contains(http.statusCode) else { throw UpdateError.http(http.statusCode) }

        let decoded: GitHubReleaseResponse
        do {
            decoded = try JSONDecoder().decode(GitHubReleaseResponse.self, from: data)
        } catch {
            throw UpdateError.downloadFailed("GitHub returned an unreadable release response.")
        }
        if decoded.draft == true || decoded.prerelease == true { throw UpdateError.noRelease }

        let trimmedTag = decoded.tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        let version: String
        if trimmedTag.hasPrefix("v") || trimmedTag.hasPrefix("V") {
            version = String(trimmedTag.dropFirst())
        } else {
            version = trimmedTag
        }

        guard let zipAsset = decoded.assets.first(where: { $0.name.lowercased() == "vpnrotator.zip" })
            ?? decoded.assets.first(where: { $0.name.lowercased().hasSuffix(".zip") }) else {
            throw UpdateError.missingAsset
        }
        let checksumAsset = decoded.assets.first(where: {
            let name = $0.name.lowercased()
            return name.hasSuffix(".sha256") || name.hasSuffix(".sha256.txt")
        })

        return UpdateRelease(
            version: version,
            tagName: decoded.tagName,
            title: decoded.name ?? "VPN Rotator \(version)",
            notes: decoded.body ?? "",
            htmlURL: decoded.htmlURL,
            zipURL: zipAsset.browserDownloadURL,
            zipName: zipAsset.name,
            checksumURL: checksumAsset?.browserDownloadURL
        )
    }

    // MARK: - Prompt

    private func promptForUpdate(_ release: UpdateRelease, current: String) -> UpdatePromptChoice {
        UpdateDialogPresenter.shared.prompt(release: release, current: current)
    }

    // MARK: - Download + install

    private func downloadAndInstall(_ release: UpdateRelease) async {
        isBusy = true
        let current = Self.currentVersion
        let progress = UpdateDialogPresenter.shared.showProgress(release: release, current: current)
        let fm = FileManager.default
        let workDir = fm.temporaryDirectory.appendingPathComponent("vpnrotator-update-\(UUID().uuidString)", isDirectory: true)

        do {
            try fm.createDirectory(at: workDir, withIntermediateDirectories: true)

            // 1. Download the latest release archive from GitHub, reporting progress.
            let zipURL = workDir.appendingPathComponent("update.zip")
            progress.fraction = nil
            progress.stage = "Downloading VPN Rotator \(release.version)…"
            progress.detail = "Fetching \(release.zipName) from GitHub Releases."
            activityText = "Downloading VPN Rotator \(release.version)…"

            try await downloadFile(from: release.zipURL, to: zipURL) { fraction in
                progress.fraction = fraction
            }

            // 2. Optional SHA-256 verification when the release ships a .sha256 file.
            if let checksumURL = release.checksumURL {
                progress.fraction = nil
                progress.stage = "Verifying the download…"
                progress.detail = "Checking the update's SHA-256 checksum."
                activityText = "Verifying the update…"
                if let checksumText = try? await fetchText(checksumURL),
                   let expected = firstSHA256Digest(in: checksumText) {
                    let actual = try sha256Hex(of: zipURL)
                    guard actual.lowercased() == expected.lowercased() else {
                        throw UpdateError.checksumMismatch
                    }
                }
            }

            // 3. Unpack and validate that this really is a newer VPN Rotator.
            progress.fraction = nil
            progress.stage = "Preparing the update…"
            progress.detail = "Unpacking and validating VPN Rotator \(release.version)."
            activityText = "Preparing the update…"
            let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            let unzip = runUpdateProcess("/usr/bin/ditto", ["-x", "-k", zipURL.path, extractDir.path], timeout: 90)
            guard unzip.status == 0 else {
                throw UpdateError.installFailed("Could not unpack the update archive.")
            }
            guard let newApp = findAppBundle(in: extractDir) else {
                throw UpdateError.invalidBundle("the archive does not contain a VPN Rotator.app")
            }
            try Self.validateBundle(newApp, expectedVersion: release.version)

            let signature = runUpdateProcess("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path], timeout: 60)
            guard signature.status == 0 else {
                throw UpdateError.invalidBundle("the app's code signature is not valid")
            }

            let destination = Self.installDestination()

            // 4. Tear down any active VPN session before the app is replaced/quit.
            progress.fraction = nil
            progress.stage = "Preparing to install…"
            progress.detail = "Closing any active VPN session before replacing the app."
            activityText = "Preparing to install…"
            _ = await Task.detached(priority: .userInitiated) {
                HelperBridge.disconnectOnTerminationIfNeeded()
            }.value

            // 5. Ask for administrator authorization and replace the old app.
            progress.fraction = nil
            progress.stage = "Waiting for administrator authorization…"
            progress.detail = "Enter your Mac password in the system dialog to replace VPN Rotator \(current) with \(release.version)."
            activityText = "Waiting for administrator authorization…"
            let script = Self.installShellScript(
                newApp: newApp,
                destination: destination,
                workDir: workDir,
                uid: getuid(),
                gid: getgid()
            )
            let result = await runInstall(script: script, release: release)
            guard result.status == 0 else {
                let lower = result.output.lowercased()
                if lower.contains("cancel") || lower.contains("-128") || lower.contains("user canceled") {
                    throw UpdateError.authorizationCancelled
                }
                let message = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                throw UpdateError.installFailed(message.isEmpty ? "The updater could not replace the app." : message)
            }

            // 6. Relaunch the freshly installed app after this process exits.
            progress.fraction = 1
            progress.stage = "Update installed. Relaunching…"
            progress.detail = "VPN Rotator \(release.version) will reopen in a moment."
            activityText = "Update installed. Relaunching…"
            Self.scheduleRelaunch(appPath: destination.path)
            try? await Task.sleep(nanoseconds: 600_000_000)
            NSApp.terminate(nil)
        } catch {
            isBusy = false
            activityText = nil
            UpdateDialogPresenter.shared.dismissProgress()
            try? fm.removeItem(at: workDir)
            if case UpdateError.authorizationCancelled = error {
                presentMessage(title: "Update Canceled", message: error.localizedDescription, style: .info)
            } else {
                presentMessage(title: "Update Failed", message: error.localizedDescription, style: .error)
            }
        }
    }

    private func runInstall(script: String, release: UpdateRelease) async -> UpdateProcessResult {
        let appleScript = "do shell script \"\(appleScriptQuoted(script))\" with prompt \"VPN Rotator needs administrator access to replace the old app with version \(release.version).\" with administrator privileges"
        return await Task.detached(priority: .userInitiated) {
            runUpdateProcess("/usr/bin/osascript", ["-e", appleScript], timeout: 300)
        }.value
    }

    private func downloadFile(from url: URL, to destination: URL, onProgress: @escaping (Double?) -> Void) async throws {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 60)
        request.setValue("VPNRotator/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        let delegate = ReleaseDownloadDelegate(destination: destination, onProgress: onProgress)
        _ = try await delegate.download(request)
    }

    private func fetchText(_ url: URL) async throws -> String {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("VPNRotator/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return ""
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func validateBundle(_ appURL: URL, expectedVersion: String) throws {
        let infoURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            throw UpdateError.invalidBundle("its Info.plist is missing or unreadable")
        }
        let expectedID = Bundle.main.bundleIdentifier ?? "local.vpnrotator.app"
        guard let bundleID = plist["CFBundleIdentifier"] as? String, bundleID == expectedID else {
            throw UpdateError.invalidBundle("the bundle identifier does not match")
        }
        guard let version = plist["CFBundleShortVersionString"] as? String,
              compareVersions(version, expectedVersion) != .orderedAscending else {
            throw UpdateError.invalidBundle("the downloaded version is older than the release")
        }
        guard let executable = plist["CFBundleExecutable"] as? String else {
            throw UpdateError.invalidBundle("its executable is not declared")
        }
        let executableURL = appURL.appendingPathComponent("Contents/MacOS/\(executable)")
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            throw UpdateError.invalidBundle("its executable is missing")
        }
    }

    private static func installDestination() -> URL {
        let running = Bundle.main.bundleURL
        if running.pathExtension.lowercased() == "app" && !running.path.contains("/AppTranslocation/") {
            return running
        }
        return URL(fileURLWithPath: "/Applications/VPNRotator.app", isDirectory: true)
    }

    private static func installShellScript(newApp: URL, destination: URL, workDir: URL, uid: uid_t, gid: gid_t) -> String {
        let old = shellQuoted(destination.path)
        let new = shellQuoted(newApp.path)
        let work = shellQuoted(workDir.path)
        return [
            "set -e",
            "OLD=\(old)",
            "NEW=\(new)",
            "WORK=\(work)",
            "BACKUP=\"${OLD}.vpnrotator-old-$$\"",
            "if [ -e \"$BACKUP\" ]; then /bin/rm -rf \"$BACKUP\"; fi",
            "if [ -e \"$OLD\" ]; then /bin/mv \"$OLD\" \"$BACKUP\"; fi",
            "if /usr/bin/ditto \"$NEW\" \"$OLD\"; then",
            "  /usr/bin/xattr -dr com.apple.quarantine \"$OLD\" >/dev/null 2>&1 || true",
            "  /usr/sbin/chown -R \(uid):\(gid) \"$OLD\" >/dev/null 2>&1 || true",
            "  /bin/rm -rf \"$BACKUP\"",
            "  /bin/rm -rf \"$WORK\"",
            "else",
            "  /bin/rm -rf \"$OLD\"",
            "  if [ -e \"$BACKUP\" ]; then /bin/mv \"$BACKUP\" \"$OLD\"; fi",
            "  exit 1",
            "fi"
        ].joined(separator: "\n")
    }

    private static func scheduleRelaunch(appPath: String) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let command = "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \(shellQuoted(appPath))"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            presentAlertFallback(title: "Update Installed", message: "VPN Rotator was updated. Open it again from Applications.")
        }
    }

    private static func presentAlertFallback(title: String, message: String) {
        Task { @MainActor in
            UpdateDialogPresenter.shared.showMessage(title: title, message: message, style: .info)
        }
    }

    private func presentMessage(title: String, message: String, style: UpdateMessageStyle) {
        UpdateDialogPresenter.shared.showMessage(title: title, message: message, style: style)
    }
}
