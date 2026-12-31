import Foundation
import AppKit

@MainActor
final class VPNManager: ObservableObject {
    static let shared = VPNManager()

    enum Phase: Equatable {
        case disconnected
        case connecting
        case connected
        case disconnecting
        case failed
    }

    @Published private(set) var phase: Phase = .disconnected
    @Published private(set) var statusText: String = "Not connected"
    @Published private(set) var realInfo: IPInfo?
    @Published private(set) var vpnInfo: IPInfo?
    @Published private(set) var activeConfigName: String?
    @Published private(set) var activeEndpoint: String?
    @Published private(set) var activePort: Int?
    @Published private(set) var connectedSince: Date?
    @Published private(set) var killSwitchActive = false
    @Published private(set) var configs: [WireGuardConfig] = []
    @Published private(set) var invalidConfigs: [String] = []
    @Published private(set) var state = PersistentState()
    @Published private(set) var busy = false
    @Published var errorMessage: String?

    let baseDir: URL
    let configsDir: URL
    let stateURL: URL
    let stagingURL: URL

    private var didStart = false

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        baseDir = home.appendingPathComponent(".vpnrotator", isDirectory: true)
        configsDir = baseDir.appendingPathComponent("configs", isDirectory: true)
        stateURL = baseDir.appendingPathComponent("state.json")
        stagingURL = baseDir.appendingPathComponent("staging.conf")
    }

    // MARK: - Lifecycle

    func start() async {
        if didStart { return }
        didStart = true
        prepareDirectories()
        loadState()
        ensureDefaultConfig()
        loadConfigs()
        await recoverSession()
    }

    private func prepareDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: configsDir, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: baseDir.path)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: configsDir.path)
    }

    private func ensureDefaultConfig() {
        let fm = FileManager.default
        try? fm.createDirectory(at: configsDir, withIntermediateDirectories: true)
        let existing = ((try? fm.contentsOfDirectory(atPath: configsDir.path)) ?? [])
            .filter { $0.lowercased().hasSuffix(".conf") }
        guard existing.isEmpty else { return }

        let candidates = [
            Bundle.main.url(forResource: "warp-default", withExtension: "conf"),
            Bundle.main.executableURL?.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/warp-default.conf"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/warp-default.conf")
        ].compactMap { $0 }
        guard let source = candidates.first(where: { fm.fileExists(atPath: $0.path) }) else { return }
        let destination = configsDir.appendingPathComponent("warp.conf")
        do {
            try fm.copyItem(at: source, to: destination)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        } catch {
            // Another process may have created it; ignore.
        }
    }

    private func loadState() {
        guard let data = try? Data(contentsOf: stateURL),
              let decoded = try? JSONDecoder().decode(PersistentState.self, from: data) else {
            state = PersistentState()
            return
        }
        state = decoded
    }

    private func saveState() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(state) else { return }
        try? data.write(to: stateURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stateURL.path)
    }

    private func recoverSession() async {
        let status = await HelperBridge.runAsync(["status"], timeout: 20)
        let tunnel = status.fields["tunnel"] == "1"
        let session = status.fields["session"] == "1"
        let rules = Int(status.fields["killswitch_rules"] ?? "0") ?? 0

        if tunnel {
            killSwitchActive = rules > 0
            phase = .connected
            statusText = "Connected"
            realInfo = state.lastBaseline
            if let active = state.activeSession {
                activeConfigName = active.configName
                activeEndpoint = active.endpoint
                activePort = active.port
                connectedSince = active.startedAt
            } else {
                activeConfigName = "Active tunnel"
            }
            vpnInfo = await IPLookup.fetch(timeout: 6)
            return
        }

        // No tunnel. Remove any leftover session/kill switch/DNS override from
        // an unclean shutdown before showing the real connection.
        if session || rules > 0 {
            _ = await HelperBridge.runAsync(["down"], timeout: 30)
        }
        if state.activeSession != nil {
            state.activeSession = nil
            saveState()
        }
        killSwitchActive = false
        phase = .disconnected
        statusText = "Not connected"
        await refreshRealInfo()
    }

    // MARK: - Configs

    func loadConfigs() {
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: configsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.pathExtension.lowercased() == "conf" }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }

        var good: [WireGuardConfig] = []
        var bad: [String] = []
        for url in files {
            do {
                good.append(try ConfigParser.parse(url: url))
            } catch {
                bad.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        configs = good
        invalidConfigs = bad
        if state.nextConfigIndex >= max(good.count, 1) { state.nextConfigIndex = 0 }
    }

    func refresh() {
        guard !busy, phase == .disconnected || phase == .failed else { return }
        Task { await performRefresh() }
    }

    private func performRefresh() async {
        busy = true
        ensureDefaultConfig()
        loadConfigs()
        await refreshRealInfo()
        busy = false
    }

    func openConfigsFolder() {
        ensureDefaultConfig()
        loadConfigs()
        NSWorkspace.shared.open(configsDir)
    }

    func addConfigs() {
        let panel = NSOpenPanel()
        panel.title = "Add WireGuard Configs"
        panel.message = "Choose one or more .conf files exported from your VPN provider (Mullvad, Proton VPN, NordVPN, self-hosted, …)."
        panel.prompt = "Add"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedFileTypes = ["conf"]
        guard panel.runModal() == .OK else { return }

        ensureDefaultConfig()
        let fm = FileManager.default
        for url in panel.urls {
            guard let data = try? Data(contentsOf: url) else { continue }
            var name = url.lastPathComponent
            if !name.lowercased().hasSuffix(".conf") { name += ".conf" }
            var destination = configsDir.appendingPathComponent(name)
            var counter = 2
            while fm.fileExists(atPath: destination.path) {
                let stem = (name as NSString).deletingPathExtension
                destination = configsDir.appendingPathComponent("\(stem)-\(counter).conf")
                counter += 1
            }
            do {
                try data.write(to: destination, options: .atomic)
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            } catch {
                errorMessage = "Could not add \(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
        loadConfigs()
    }

    // MARK: - Real connection info

    func refreshRealInfo() async {
        guard phase == .disconnected || phase == .failed else { return }
        let expected = state.lastBaseline?.ip
        var info: IPInfo?
        for attempt in 0..<4 {
            info = await IPLookup.fetch(timeout: attempt == 0 ? 6 : 4)
            if let info = info {
                if let expected = expected, info.ip != expected, attempt < 3 {
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    continue
                }
                break
            }
            if attempt < 3 { try? await Task.sleep(nanoseconds: 500_000_000) }
        }
        if let info = info {
            realInfo = info
            state.lastBaseline = info
            saveState()
        }
    }

    // MARK: - Connect / Disconnect

    func toggle() {
        guard !busy else { return }
        switch phase {
        case .connected:
            Task { await disconnect() }
        case .disconnected, .failed:
            Task { await connect() }
        case .connecting, .disconnecting:
            break
        }
    }

    private func orderedCandidates(_ all: [WireGuardConfig]) -> [WireGuardConfig] {
        let count = all.count
        guard count > 0 else { return [] }
        let start = ((state.nextConfigIndex % count) + count) % count
        let rotated = Array(all[start..<count] + all[0..<start])
        let used = Set(state.usedIPs)
        let unseen = rotated.filter { cfg in
            guard let last = state.configLastIP[cfg.id] else { return true }
            return !used.contains(last)
        }
        let unseenIDs = Set(unseen.map { $0.id })
        let seen = rotated.filter { !unseenIDs.contains($0.id) }
        return unseen + seen
    }

    private func pickFreshPort() -> Int? {
        ConfigParser.pickPort(used: Set(state.usedPorts))
    }

    func connect() async {
        guard !busy, phase != .connected, phase != .connecting else { return }
        busy = true
        errorMessage = nil
        vpnInfo = nil
        killSwitchActive = false
        activeConfigName = nil
        activeEndpoint = nil
        activePort = nil
        connectedSince = nil
        phase = .connecting
        defer { busy = false }

        statusText = "Checking your real connection…"
        guard let baseline = await IPLookup.fetch(timeout: 6), ConfigParser.isIPAddress(baseline.ip) else {
            phase = .failed
            statusText = "Not connected"
            errorMessage = "Couldn't reach the internet to check your current IP. Reconnect to Wi-Fi and try again."
            return
        }
        realInfo = baseline
        state.lastBaseline = baseline
        saveState()
        let baselineIP = baseline.ip

        ensureDefaultConfig()
        loadConfigs()
        let allConfigs = configs
        guard !allConfigs.isEmpty else {
            phase = .failed
            statusText = "Not connected"
            let detail = invalidConfigs.first.map { " (\($0))" } ?? ""
            errorMessage = "No usable WireGuard configs were found in \(configsDir.path)\(detail). Add a .conf file from your VPN provider and press Refresh."
            return
        }

        let ordered = orderedCandidates(allConfigs)
        var queue: [WireGuardConfig] = Array(ordered.prefix(8))
        // With a single server (WARP), reconnect a few times if the provider
        // hands back an IP we have already used.
        if allConfigs.count == 1 { queue = Array(repeating: allConfigs[0], count: 4) }

        var failures: [String] = []
        var reusedCount = 0

        for (attemptIndex, cfg) in queue.enumerated() {
            if Task.isCancelled { break }
            if queue.count > 1 {
                statusText = "Attempt \(attemptIndex + 1) of \(queue.count) · \(cfg.name)"
            } else {
                statusText = "Connecting to \(cfg.name)…"
            }

            guard let port = pickFreshPort() else {
                phase = .failed
                statusText = "Not connected"
                errorMessage = "The local port pool is exhausted. Reset ~/.vpnrotator/state.json to start a fresh rotation history."
                return
            }
            // Reserve this port forever before it is ever handed to WireGuard.
            state.usedPorts.append(port)
            saveState()

            let prepared: PreparedTunnel
            do {
                prepared = try ConfigParser.prepare(config: cfg, listenPort: port)
            } catch {
                failures.append("\(cfg.name): \(error.localizedDescription)")
                continue
            }

            do {
                try prepared.text.write(to: stagingURL, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stagingURL.path)
            } catch {
                failures.append("\(cfg.name): could not stage config (\(error.localizedDescription))")
                continue
            }

            statusText = "Enabling kill switch and opening \(cfg.name)…"
            let upResult = await HelperBridge.runAsync(["up", stagingURL.path, prepared.pfEndpoints.joined(separator: ",")], timeout: 60)
            if !upResult.ok {
                try? FileManager.default.removeItem(at: stagingURL)
                _ = await HelperBridge.runAsync(["down"], timeout: 30)
                failures.append("\(cfg.name): \(upResult.message)")
                continue
            }
            killSwitchActive = true

            statusText = "Waiting for traffic to exit through \(cfg.name)…"
            var exitInfo: IPInfo?
            let deadline = Date().addingTimeInterval(11)
            while Date() < deadline {
                if let info = await IPLookup.fetch(timeout: 4), ConfigParser.isIPAddress(info.ip), info.ip != baselineIP {
                    exitInfo = info
                    break
                }
                if Task.isCancelled { break }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }

            guard let exit = exitInfo else {
                _ = await HelperBridge.runAsync(["down"], timeout: 30)
                killSwitchActive = false
                failures.append("\(cfg.name): tunnel came up but traffic did not leave through it")
                continue
            }

            if state.usedIPs.contains(exit.ip) {
                _ = await HelperBridge.runAsync(["down"], timeout: 30)
                killSwitchActive = false
                reusedCount += 1
                failures.append("\(cfg.name): provider returned previously used IP \(exit.ip)")
                statusText = "Got a used IP (\(exit.ip)) — rotating…"
                continue
            }

            // Success: everything is verified.
            state.usedIPs.append(exit.ip)
            state.configLastIP[cfg.id] = exit.ip
            if let idx = allConfigs.firstIndex(where: { $0.id == cfg.id }) {
                state.nextConfigIndex = (idx + 1) % allConfigs.count
            }
            state.totalConnections += 1
            let session = ActiveSession(
                configID: cfg.id,
                configName: cfg.name,
                port: port,
                endpoint: prepared.displayEndpoint,
                exitIP: exit.ip,
                startedAt: Date()
            )
            state.activeSession = session
            saveState()

            activeConfigName = cfg.name
            activeEndpoint = prepared.displayEndpoint
            activePort = port
            connectedSince = session.startedAt
            vpnInfo = exit
            killSwitchActive = true
            phase = .connected
            statusText = "Connected"
            errorMessage = nil
            return
        }

        // Every candidate failed.
        phase = .failed
        statusText = "Not connected"
        killSwitchActive = false
        vpnInfo = nil
        activeConfigName = nil
        activeEndpoint = nil
        activePort = nil
        connectedSince = nil
        if Task.isCancelled {
            errorMessage = "Connection cancelled."
        } else if reusedCount == queue.count, let last = failures.last {
            errorMessage = "Every attempt reused an IP you've already connected from. \(last). Press Connect to try again, or add configs from more servers/locations."
        } else if let last = failures.last {
            errorMessage = "Couldn't connect. \(last)"
        } else {
            errorMessage = "Couldn't establish a new VPN connection. Make sure you're online and try again."
        }
    }

    func disconnect() async {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        phase = .disconnecting
        statusText = "Turning off the tunnel and restoring your connection…"
        defer { busy = false }

        let expectedIP = state.lastBaseline?.ip
        let downResult = await HelperBridge.runAsync(["down"], timeout: 45)
        killSwitchActive = false
        vpnInfo = nil
        activeConfigName = nil
        activeEndpoint = nil
        activePort = nil
        connectedSince = nil

        var restored: IPInfo?
        let deadline = Date().addingTimeInterval(12)
        while Date() < deadline {
            if let info = await IPLookup.fetch(timeout: 4) {
                restored = info
                if expectedIP == nil || info.ip == expectedIP { break }
            }
            try? await Task.sleep(nanoseconds: 600_000_000)
        }
        if let info = restored {
            realInfo = info
            state.lastBaseline = info
        }
        state.activeSession = nil
        saveState()
        phase = .disconnected
        statusText = "Not connected"

        if !downResult.ok {
            errorMessage = "Disconnect reported an error: \(downResult.message)"
        } else if let expected = expectedIP, let info = restored, info.ip != expected {
            errorMessage = "Disconnected, but this Mac now has \(info.ip) instead of \(expected). Your ISP may have assigned a new address."
        } else if restored == nil {
            errorMessage = "Disconnected, but the internet didn't come back yet. Check Wi-Fi, then press Refresh."
        }
    }
}
