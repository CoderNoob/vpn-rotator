import Foundation
import Darwin

enum ConfigError: LocalizedError {
    case invalid(String)
    case unresolvable(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let why): return why
        case .unresolvable(let host): return "could not resolve endpoint \(host)"
        }
    }
}

enum ConfigParser {
    private static let interfaceKeys: [String: String] = [
        "privatekey": "PrivateKey",
        "address": "Address",
        "dns": "DNS",
        "mtu": "MTU"
    ]
    private static let peerKeys: [String: String] = [
        "publickey": "PublicKey",
        "presharedkey": "PresharedKey",
        "endpoint": "Endpoint",
        "persistentkeepalive": "PersistentKeepalive"
    ]

    // MARK: - Parsing

    static func parse(url: URL) throws -> WireGuardConfig {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else {
            throw ConfigError.invalid("file is not readable UTF-8 text")
        }
        let text = raw.replacingOccurrences(of: "\u{FEFF}", with: "")
        let stem = prettifyName(url.deletingPathExtension().lastPathComponent)

        var displayName: String?
        var section = ""
        var sawInterface = false
        var iface: [String: String] = [:]
        var peers: [[String: String]] = []

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.hasPrefix("#") || line.hasPrefix(";") {
                let comment = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                if displayName == nil, comment.lowercased().hasPrefix("name:") {
                    let value = comment.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty { displayName = String(value.prefix(48)) }
                }
                continue
            }
            let content: String
            if let hash = line.firstIndex(of: "#") {
                content = String(line[..<hash]).trimmingCharacters(in: .whitespaces)
            } else {
                content = line
            }
            if content.isEmpty { continue }

            if content.hasPrefix("["), content.hasSuffix("]") {
                let sec = content.dropFirst().dropLast().trimmingCharacters(in: .whitespaces).lowercased()
                section = sec
                if sec == "interface" { sawInterface = true }
                if sec == "peer" { peers.append([:]) }
                continue
            }

            guard let eq = content.firstIndex(of: "=") else { continue }
            let key = content[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            let value = content[content.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            switch section {
            case "interface":
                if let canonical = interfaceKeys[key] { iface[canonical] = value }
            case "peer":
                if let canonical = peerKeys[key], !peers.isEmpty {
                    peers[peers.count - 1][canonical] = value
                }
            default:
                break
            }
        }

        guard sawInterface else { throw ConfigError.invalid("missing [Interface] section") }
        guard let privateKey = iface["PrivateKey"], isValidKey(privateKey) else {
            throw ConfigError.invalid("missing or invalid PrivateKey")
        }
        guard let addresses = iface["Address"], isValidAddresses(addresses) else {
            throw ConfigError.invalid("missing or invalid Address")
        }
        guard !peers.isEmpty else { throw ConfigError.invalid("missing [Peer] section") }

        var parsedPeers: [WireGuardPeer] = []
        for (index, p) in peers.enumerated() {
            let label = peers.count > 1 ? "peer \(index + 1)" : "peer"
            guard let pub = p["PublicKey"], isValidKey(pub) else {
                throw ConfigError.invalid("\(label): missing or invalid PublicKey")
            }
            if let psk = p["PresharedKey"], !psk.isEmpty, !isValidKey(psk) {
                throw ConfigError.invalid("\(label): invalid PresharedKey")
            }
            guard let endpoint = p["Endpoint"], let split = splitEndpoint(endpoint) else {
                throw ConfigError.invalid("\(label): missing or invalid Endpoint (expected host:port)")
            }
            var keepalive: String?
            if let ka = p["PersistentKeepalive"], let n = Int(ka), (0...65535).contains(n) {
                keepalive = String(n)
            }
            parsedPeers.append(WireGuardPeer(
                publicKey: pub,
                presharedKey: p["PresharedKey"].flatMap { $0.isEmpty ? nil : $0 },
                endpointHost: split.host,
                endpointPort: split.port,
                persistentKeepalive: keepalive
            ))
        }

        var mtu: String?
        if let m = iface["MTU"], let n = Int(m), (576...1500).contains(n) {
            mtu = String(n)
        }
        let dns = sanitizeDNS(iface["DNS"])
        let name = cleanName(displayName ?? stem)
        guard !name.isEmpty else { throw ConfigError.invalid("empty name") }

        return WireGuardConfig(
            id: url.lastPathComponent,
            name: name,
            path: url,
            privateKey: privateKey,
            addresses: addresses,
            dns: dns,
            mtu: mtu,
            peers: parsedPeers,
            rawEndpoint: parsedPeers.map { "\($0.endpointHost):\($0.endpointPort)" }.joined(separator: ", ")
        )
    }

    // MARK: - Preparing a tunnel config

    static func prepare(config: WireGuardConfig, listenPort: Int) throws -> PreparedTunnel {
        var pfEndpoints: [String] = []
        var displayParts: [String] = []
        var peerBlocks: [String] = []

        for peer in config.peers {
            let candidates = resolveHost(peer.endpointHost)
            guard let ip = candidates.first else {
                throw ConfigError.unresolvable(peer.endpointHost)
            }
            let ipForm = ip.contains(":") ? "[\(ip)]" : ip
            let pfEntry = "\(ipForm):\(peer.endpointPort)"
            if !pfEndpoints.contains(pfEntry) { pfEndpoints.append(pfEntry) }

            let hostDisplay: String
            if peer.endpointHost.contains(":") && !peer.endpointHost.hasPrefix("[") {
                hostDisplay = "[\(peer.endpointHost)]"
            } else {
                hostDisplay = peer.endpointHost
            }
            let display = "\(hostDisplay):\(peer.endpointPort)"
            if !displayParts.contains(display) { displayParts.append(display) }

            var lines = ["[Peer]", "PublicKey = \(peer.publicKey)"]
            if let psk = peer.presharedKey, !psk.isEmpty {
                lines.append("PresharedKey = \(psk)")
            }
            lines.append("Endpoint = \(ipForm):\(peer.endpointPort)")
            // Always force a full tunnel: every IPv4 and IPv6 request goes inside WireGuard.
            lines.append("AllowedIPs = 0.0.0.0/0, ::/0")
            if let ka = peer.persistentKeepalive, !ka.isEmpty {
                lines.append("PersistentKeepalive = \(ka)")
            }
            peerBlocks.append(lines.joined(separator: "\n"))
        }

        guard !pfEndpoints.isEmpty else { throw ConfigError.invalid("no usable peer endpoint") }

        var lines = ["[Interface]", "PrivateKey = \(config.privateKey)", "Address = \(config.addresses)"]
        lines.append("DNS = \(config.dns ?? "1.1.1.1, 1.0.0.1")")
        if let mtu = config.mtu, !mtu.isEmpty { lines.append("MTU = \(mtu)") }
        lines.append("ListenPort = \(listenPort)")

        let text = "# Generated by VPN Rotator for \(config.name)\n"
            + lines.joined(separator: "\n")
            + "\n\n"
            + peerBlocks.joined(separator: "\n\n")
            + "\n"

        return PreparedTunnel(
            config: config,
            text: text,
            listenPort: listenPort,
            pfEndpoints: pfEndpoints,
            displayEndpoint: displayParts.joined(separator: ", ")
        )
    }

    static func pickPort(used: Set<Int>) -> Int? {
        var available: [Int] = []
        available.reserveCapacity(29152)
        for port in 20000...49151 where !used.contains(port) {
            available.append(port)
        }
        return available.randomElement()
    }

    // MARK: - Endpoint resolution

    static func resolveHost(_ host: String) -> [String] {
        let bare = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        if isIPAddress(bare) { return [bare] }

        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_protocol = IPPROTO_UDP
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(bare, nil, &hints, &result) == 0, let first = result else { return [] }
        defer { freeaddrinfo(first) }

        var v4: [String] = []
        var v6: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let info = cursor {
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let rc = getnameinfo(info.pointee.ai_addr, info.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST)
            if rc == 0 {
                let value = String(cString: buffer)
                if value.contains(":") {
                    if !v6.contains(value) { v6.append(value) }
                } else if !v4.contains(value) {
                    v4.append(value)
                }
            }
            cursor = info.pointee.ai_next
        }
        // Prefer IPv4 so tunnels work on networks without IPv6.
        return v4 + v6
    }

    // MARK: - Validation helpers

    static func isIPAddress(_ value: String) -> Bool {
        let s = value.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, !s.contains("/") else { return false }
        var v4 = in_addr()
        var v6 = in6_addr()
        return s.withCString { ptr in
            inet_pton(AF_INET, ptr, &v4) == 1 || inet_pton(AF_INET6, ptr, &v6) == 1
        }
    }

    static func splitEndpoint(_ value: String) -> (host: String, port: Int)? {
        let s = value.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("[") {
            guard let close = s.firstIndex(of: "]") else { return nil }
            let host = String(s[s.index(after: s.startIndex)..<close])
            let rest = s[s.index(after: close)...]
            guard !host.isEmpty, rest.hasPrefix(":"), let port = Int(rest.dropFirst()), (1...65535).contains(port) else { return nil }
            return (host, port)
        }
        guard let colon = s.lastIndex(of: ":"), s[s.startIndex..<colon].filter({ $0 == ":" }).isEmpty else { return nil }
        let host = String(s[..<colon])
        let portString = String(s[s.index(after: colon)...])
        guard !host.isEmpty, let port = Int(portString), (1...65535).contains(port) else { return nil }
        return (host, port)
    }

    private static func isValidKey(_ value: String) -> Bool {
        let chars = Array(value)
        guard chars.count == 44, chars.last == "=" else { return false }
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
        return chars.dropLast().allSatisfy { allowed.contains($0) }
    }

    private static func isValidAddresses(_ value: String) -> Bool {
        let entries = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !entries.isEmpty else { return false }
        for entry in entries {
            let parts = entry.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2, let prefix = Int(parts[1]) else { return false }
            let host = parts[0]
            let isV6 = host.contains(":")
            let isV4 = host.contains(".") && !isV6
            guard isV4 || isV6 else { return false }
            guard (0...128).contains(prefix), prefix <= (isV6 ? 128 : 32) else { return false }
        }
        return true
    }

    private static func sanitizeDNS(_ value: String?) -> String? {
        guard let value = value else { return nil }
        let valid = value.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { isIPAddress($0) }
        return valid.isEmpty ? nil : valid.joined(separator: ", ")
    }

    private static func prettifyName(_ raw: String) -> String {
        let spaced = raw
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: ".", with: " ")
        let words = spaced.split(separator: " ").map { String($0) }
        return words.map { word in
            // Keep short all-caps tags like "US" uppercase; capitalise other words.
            if word.count <= 3 && word == word.uppercased() { return word }
            return word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    private static func cleanName(_ raw: String) -> String {
        let singleLine = raw.components(separatedBy: .newlines).joined(separator: " ")
        let collapsed = singleLine.split(separator: " ").joined(separator: " ")
        return String(collapsed.prefix(48))
    }
}
