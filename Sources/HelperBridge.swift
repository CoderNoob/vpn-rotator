import Foundation

struct HelperResult {
    let ok: Bool
    let message: String
    let fields: [String: String]
}

/// Runs the bundled root helper script. Tries passwordless `sudo -n` first
/// (instant on Macs configured with NOPASSWD) and falls back to the standard
/// macOS administrator prompt via osascript.
enum HelperBridge {
    static var helperPath: String {
        if let url = Bundle.main.url(forResource: "vpn-helper", withExtension: "sh") {
            return url.path
        }
        // Development fallback when running outside an app bundle.
        if let exe = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let contents = exe.deletingLastPathComponent().deletingLastPathComponent()
            let candidate = contents.appendingPathComponent("Resources/vpn-helper.sh").path
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return FileManager.default.currentDirectoryPath + "/Resources/vpn-helper.sh"
    }

    static func runAsync(_ args: [String], timeout: TimeInterval = 60) async -> HelperResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runSync(args, timeout: timeout))
            }
        }
    }

    static func runSync(_ args: [String], timeout: TimeInterval = 60) -> HelperResult {
        let helper = helperPath
        let isStatus = args.first == "status"

        // 1. Passwordless sudo.
        let sudoResult = exec("/usr/bin/sudo", ["-n", "/bin/bash", helper] + args, timeout: timeout)
        if let r = sudoResult, r.status == 0 {
            return parse(r.output, ok: true, isStatus: isStatus)
        }
        let sudoOutput = sudoResult?.output.lowercased() ?? ""
        let needsPassword = sudoOutput.contains("password is required")
            || sudoOutput.contains("a terminal is required")
            || sudoOutput.contains("no tty present")
        if let r = sudoResult, !needsPassword, r.status != 126, r.status != 127 {
            // sudo worked and the helper itself reported a failure.
            return parse(r.output, ok: false, isStatus: isStatus)
        }

        // 2. Standard macOS administrator prompt.
        let command = (["/bin/bash", helper] + args).map(shellQuote).joined(separator: " ")
        let script = "do shell script \"\(escapeAppleScript(command))\" with prompt \"VPN Rotator needs administrator access to change your VPN connection.\" with administrator privileges"
        if let r = exec("/usr/bin/osascript", ["-e", script], timeout: timeout) {
            return parse(r.output, ok: r.status == 0, isStatus: isStatus)
        }
        return HelperResult(ok: false, message: "Could not run the privileged helper.", fields: [:])
    }

    /// Called from the app delegate right before the process exits so closing
    /// the app never leaves a tunnel or kill switch behind.
    static func disconnectOnTerminationIfNeeded() {
        let stateURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".vpnrotator/state.json")
        var hasSession = false
        if let data = try? Data(contentsOf: stateURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let active = obj["activeSession"], !(active is NSNull) {
            hasSession = true
        }
        let status = runSync(["status"], timeout: 15)
        let tunnel = status.fields["tunnel"] == "1"
        let session = status.fields["session"] == "1"
        let rules = Int(status.fields["killswitch_rules"] ?? "0") ?? 0
        if hasSession || tunnel || session || rules > 0 {
            _ = runSync(["down"], timeout: 30)
        }
    }

    // MARK: - Parsing

    static func parse(_ output: String, ok: Bool, isStatus: Bool) -> HelperResult {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = trimmed.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).map(String.init)
        var fields: [String: String] = [:]
        for line in lines {
            for token in line.split(separator: " ") {
                let parts = token.split(separator: "=", maxSplits: 1).map(String.init)
                if parts.count == 2 {
                    fields[parts[0]] = parts[1]
                }
            }
        }

        var message = lines.last ?? ""
        if let err = lines.last(where: { $0.hasPrefix("ERR") }) {
            message = err
        } else if let okLine = lines.last(where: { $0.hasPrefix("OK") }) {
            message = okLine
        }
        for prefix in ["ERR ", "OK "] where message.hasPrefix(prefix) {
            message = String(message.dropFirst(prefix.count))
        }
        if message.isEmpty {
            message = ok ? "Done" : "The privileged helper failed."
        }
        return HelperResult(ok: ok, message: message, fields: fields)
    }

    // MARK: - Process helpers

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func escapeAppleScript(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func exec(_ path: String, _ args: [String], timeout: TimeInterval) -> (status: Int32, output: String)? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            return nil
        }

        let watchdog = DispatchWorkItem {
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: watchdog)

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()

        let output = String(data: data, encoding: .utf8) ?? ""
        return (process.terminationStatus, output)
    }
}
