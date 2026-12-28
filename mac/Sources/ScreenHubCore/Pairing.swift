import Foundation

/// Pairing payload encoded inside the Mac's QR code for direct Wi-Fi setup.
public struct PairingInfo: Equatable {
    public static let scheme = "screenhub"
    public static let uriVersion = 1
    public static let maxNameUTF8Bytes = 48

    public var host: String
    public var port: UInt16
    public var token: String
    public var fingerprint: String
    public var name: String

    public init(host: String, port: UInt16, token: String, fingerprint: String, name: String) {
        self.host = host
        self.port = port
        self.token = token
        self.fingerprint = fingerprint.lowercased()
        self.name = Self.truncateUTF8(name, maxBytes: Self.maxNameUTF8Bytes)
    }

    /// Short prefix placed in the Bonjour TXT record so paired devices recognize this Mac.
    public var fingerprintPrefix: String {
        String(fingerprint.prefix(16))
    }

    /// Builds `screenhub://pair?v=1&h=...&p=...&t=...&f=...&n=...`.
    public func uri() -> String {
        let safeName = Self.percentEncodeQueryValue(Self.truncateUTF8(name, maxBytes: Self.maxNameUTF8Bytes))
        let safeHost = Self.percentEncodeQueryValue(host)
        let safeToken = Self.percentEncodeQueryValue(token)
        let safeFingerprint = fingerprint.lowercased()
        return "\(Self.scheme)://pair?v=\(Self.uriVersion)&h=\(safeHost)&p=\(port)&t=\(safeToken)&f=\(safeFingerprint)&n=\(safeName)"
    }

    public static func parse(_ raw: String) -> PairingInfo? {
        guard let components = URLComponents(string: raw),
              components.scheme?.lowercased() == scheme,
              components.host?.lowercased() == "pair",
              let items = components.queryItems
        else { return nil }

        var values: [String: String] = [:]
        for item in items {
            if let value = item.value {
                values[item.name] = value
            }
        }

        guard values["v"] == String(uriVersion),
              let host = values["h"], !host.isEmpty,
              let portString = values["p"], let port = UInt16(portString), port > 0,
              let token = values["t"], !token.isEmpty,
              let rawFingerprint = values["f"], isValidFingerprint(rawFingerprint)
        else { return nil }

        let name = values["n"].flatMap { $0.isEmpty ? nil : $0 } ?? "Mac"
        return PairingInfo(host: host, port: port, token: token, fingerprint: rawFingerprint.lowercased(), name: name)
    }

    public static func isValidFingerprint(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard bytes.count == 64 else { return false }
        return bytes.allSatisfy { b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x46) || (b >= 0x61 && b <= 0x66)
        }
    }

    /// Selects the best IPv4 LAN address from `(interfaceName, ipv4Address)` candidates.
    public static func selectLanAddress(_ candidates: [(interface: String, address: String)]) -> String? {
        var best: (score: Int, address: String)?
        for candidate in candidates {
            let iface = candidate.interface.lowercased()
            let addr = candidate.address
            guard isUsableInterface(iface), let isPrivate = classifyIPv4(addr) else { continue }
            let score = scoreCandidate(interface: iface, isPrivate: isPrivate)
            if best == nil || score > best!.score {
                best = (score, addr)
            }
        }
        return best?.address
    }

    private static func isUsableInterface(_ iface: String) -> Bool {
        let excludedPrefixes = ["lo", "utun", "awdl", "llw", "anpi", "ipsec", "ppp", "gif", "stf"]
        return !iface.isEmpty && !excludedPrefixes.contains(where: iface.hasPrefix)
    }

    /// Returns `true` for RFC1918 private IPv4, `false` for other routable IPv4, or `nil` to ignore.
    private static func classifyIPv4(_ address: String) -> Bool? {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [Int] = []
        octets.reserveCapacity(4)
        for part in parts {
            guard !part.isEmpty, let value = Int(part), (0...255).contains(value) else { return nil }
            octets.append(value)
        }
        // Loopback (127.0.0.0/8), unspecified (0.0.0.0/8), and link-local (169.254.0.0/16).
        if octets[0] == 127 || octets[0] == 0 || (octets[0] == 169 && octets[1] == 254) {
            return nil
        }
        if octets[0] == 192 && octets[1] == 168 { return true }
        if octets[0] == 10 { return true }
        if octets[0] == 172 && (16...31).contains(octets[1]) { return true }
        return false
    }

    private static func scoreCandidate(interface iface: String, isPrivate: Bool) -> Int {
        if iface == "en0" && isPrivate { return 500 }
        if iface.hasPrefix("en") && isPrivate { return 400 }
        if isPrivate { return 300 }
        if iface == "en0" || iface.hasPrefix("en") { return 200 }
        return 100
    }

    static func truncateUTF8(_ value: String, maxBytes: Int) -> String {
        var result = ""
        var used = 0
        for character in value {
            let count = String(character).utf8.count
            if used + count > maxBytes { break }
            result.append(character)
            used += count
        }
        return result
    }

    private static func percentEncodeQueryValue(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
