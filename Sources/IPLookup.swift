import Foundation

/// Looks up the public IP + geolocation. Two providers are queried in
/// parallel and the first valid answer wins; ipify is used as an IP-only
/// fallback. Nothing is cached, so after connecting/disconnecting we always
/// see the live exit address.
enum IPLookup {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 14
        config.httpAdditionalHeaders = ["Cache-Control": "no-cache", "Pragma": "no-cache"]
        return URLSession(configuration: config)
    }()

    static func fetch(timeout: TimeInterval = 6) async -> IPInfo? {
        async let whoisTask = fetchWhois(timeout: timeout)
        async let ipinfoTask = fetchIPInfo(timeout: timeout)
        let whois = await whoisTask
        let ipinfo = await ipinfoTask
        if let whois = whois { return whois }
        if let ipinfo = ipinfo { return ipinfo }
        return await fetchIpify(timeout: timeout)
    }

    private static func fetchWhois(timeout: TimeInterval) async -> IPInfo? {
        guard let url = URL(string: "https://ipwho.is/") else { return nil }
        guard let data = await get(url, timeout: timeout) else { return nil }
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let obj = raw as? [String: Any] else { return nil }
        if let success = obj["success"] as? Bool, success == false { return nil }
        guard let ip = obj["ip"] as? String, ConfigParser.isIPAddress(ip) else { return nil }
        let conn = obj["connection"] as? [String: Any]
        let org = (conn?["org"] as? String) ?? (conn?["isp"] as? String) ?? ""
        return IPInfo(
            ip: ip,
            city: obj["city"] as? String ?? "",
            region: obj["region"] as? String ?? "",
            country: obj["country"] as? String ?? "",
            org: org
        )
    }

    private static func fetchIPInfo(timeout: TimeInterval) async -> IPInfo? {
        guard let url = URL(string: "https://ipinfo.io/json") else { return nil }
        guard let data = await get(url, timeout: timeout) else { return nil }
        guard let raw = try? JSONSerialization.jsonObject(with: data),
              let obj = raw as? [String: Any] else { return nil }
        guard let ip = obj["ip"] as? String, ConfigParser.isIPAddress(ip) else { return nil }
        return IPInfo(
            ip: ip,
            city: obj["city"] as? String ?? "",
            region: obj["region"] as? String ?? "",
            country: obj["country"] as? String ?? "",
            org: obj["org"] as? String ?? ""
        )
    }

    private static func fetchIpify(timeout: TimeInterval) async -> IPInfo? {
        guard let url = URL(string: "https://api.ipify.org") else { return nil }
        guard let data = await get(url, timeout: timeout) else { return nil }
        let ip = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard ConfigParser.isIPAddress(ip) else { return nil }
        return IPInfo(ip: ip, city: "", region: "", country: "", org: "")
    }

    private static func get(_ url: URL, timeout: TimeInterval) async -> Data? {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            return data
        } catch {
            return nil
        }
    }
}
