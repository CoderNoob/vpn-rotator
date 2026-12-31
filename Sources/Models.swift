import Foundation

struct IPInfo: Codable, Equatable {
    var ip: String
    var city: String
    var region: String
    var country: String
    var org: String

    var locationLine: String {
        let parts = [city, region, country]
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "Unknown location" : parts.joined(separator: ", ")
    }

    var shortLocation: String {
        let parts = [city, country].filter { !$0.isEmpty }
        return parts.isEmpty ? "Unknown" : parts.joined(separator: ", ")
    }

    var ispLine: String {
        org.isEmpty ? "Unknown network" : org
    }
}

struct WireGuardPeer {
    var publicKey: String
    var presharedKey: String?
    var endpointHost: String
    var endpointPort: Int
    var persistentKeepalive: String?
}

struct WireGuardConfig: Identifiable, Equatable {
    let id: String
    let name: String
    let path: URL
    let privateKey: String
    let addresses: String
    let dns: String?
    let mtu: String?
    let peers: [WireGuardPeer]
    let rawEndpoint: String

    static func == (lhs: WireGuardConfig, rhs: WireGuardConfig) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.rawEndpoint == rhs.rawEndpoint
    }
}

struct PreparedTunnel {
    let config: WireGuardConfig
    let text: String
    let listenPort: Int
    let pfEndpoints: [String]       // "ip:port" or "[ipv6]:port", resolved
    let displayEndpoint: String     // human readable, original host:port
}

struct ActiveSession: Codable, Equatable {
    var configID: String
    var configName: String
    var port: Int
    var endpoint: String
    var exitIP: String
    var startedAt: Date
}

struct PersistentState: Codable {
    var usedPorts: [Int] = []
    var usedIPs: [String] = []
    var configLastIP: [String: String] = [:]
    var nextConfigIndex: Int = 0
    var totalConnections: Int = 0
    var lastBaseline: IPInfo?
    var activeSession: ActiveSession?

    init() {}

    enum CodingKeys: String, CodingKey {
        case usedPorts, usedIPs, configLastIP, nextConfigIndex, totalConnections, lastBaseline, activeSession
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        usedPorts = try c.decodeIfPresent([Int].self, forKey: .usedPorts) ?? []
        usedIPs = try c.decodeIfPresent([String].self, forKey: .usedIPs) ?? []
        configLastIP = try c.decodeIfPresent([String: String].self, forKey: .configLastIP) ?? [:]
        nextConfigIndex = try c.decodeIfPresent(Int.self, forKey: .nextConfigIndex) ?? 0
        totalConnections = try c.decodeIfPresent(Int.self, forKey: .totalConnections) ?? 0
        lastBaseline = try c.decodeIfPresent(IPInfo.self, forKey: .lastBaseline)
        activeSession = try c.decodeIfPresent(ActiveSession.self, forKey: .activeSession)
    }
}
