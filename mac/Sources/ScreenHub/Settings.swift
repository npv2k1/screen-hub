import Foundation

enum Settings {
    private static let defaults = UserDefaults.standard

    static func registerDefaults() {
        defaults.register(defaults: ["autoOpen": true, "hiDPI": true])
    }

    static var autoOpen: Bool {
        get { defaults.bool(forKey: "autoOpen") }
        set { defaults.set(newValue, forKey: "autoOpen") }
    }

    static var hiDPI: Bool {
        get { defaults.bool(forKey: "hiDPI") }
        set { defaults.set(newValue, forKey: "hiDPI") }
    }

    /// The secret that phones must present. Created once, so that paired phones stay paired.
    static func token() -> String {
        if let token = defaults.string(forKey: "token") { return token }
        // SystemRandomNumberGenerator is cryptographically secure on Apple platforms.
        let token = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        defaults.set(token, forKey: "token")
        return token
    }
}
