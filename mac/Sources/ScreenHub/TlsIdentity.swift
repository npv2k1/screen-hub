import CryptoKit
import Foundation
import Network
import Security

/// Holds a persistent self-signed ECDSA P-256 TLS identity for the LAN listener.
/// Loaded into a private temporary keychain so macOS never prompts for Keychain access.
final class TlsIdentity {
    let identity: SecIdentity
    /// Lowercase SHA-256 hex fingerprint of the DER-encoded certificate.
    let fingerprint: String

    private let keychain: SecKeychain
    private let keychainURL: URL

    private init(identity: SecIdentity, fingerprint: String, keychain: SecKeychain, keychainURL: URL) {
        self.identity = identity
        self.fingerprint = fingerprint
        self.keychain = keychain
        self.keychainURL = keychainURL
    }

    deinit {
        SecKeychainDelete(keychain)
        try? FileManager.default.removeItem(at: keychainURL)
    }

    static func loadOrCreate(in directory: URL? = nil) -> TlsIdentity? {
        let dir = directory ?? defaultDirectory()
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            return nil
        }

        let p12URL = dir.appendingPathComponent("identity.p12")
        let certDerURL = dir.appendingPathComponent("cert.der")
        let passURL = dir.appendingPathComponent("passphrase")

        if let existing = load(p12URL: p12URL, certDerURL: certDerURL, passURL: passURL) {
            return existing
        }
        guard generate(in: dir, p12URL: p12URL, certDerURL: certDerURL, passURL: passURL) else {
            return nil
        }
        return load(p12URL: p12URL, certDerURL: certDerURL, passURL: passURL)
    }

    func tlsOptions() -> NWProtocolTLS.Options {
        let options = NWProtocolTLS.Options()
        if let secIdentity = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(options.securityProtocolOptions, secIdentity)
        }
        sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
        return options
    }

    private static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("io.github.npv2k1.screenhub", isDirectory: true)
    }

    private static func randomHex(bytes: Int) -> String {
        (0..<bytes).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }

    private static func load(p12URL: URL, certDerURL: URL, passURL: URL) -> TlsIdentity? {
        guard let p12Data = try? Data(contentsOf: p12URL),
              let certDer = try? Data(contentsOf: certDerURL),
              let passphraseData = try? Data(contentsOf: passURL),
              !p12Data.isEmpty, !certDer.isEmpty
        else { return nil }
        let passphrase = String(decoding: passphraseData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !passphrase.isEmpty else { return nil }

        let keychainURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("screenhub-\(UUID().uuidString).keychain-db")
        let keychainPassword = Array(randomHex(bytes: 24).utf8)
        var createdKeychain: SecKeychain?
        let createStatus = keychainPassword.withUnsafeBytes { rawBuffer in
            SecKeychainCreate(
                keychainURL.path,
                UInt32(rawBuffer.count),
                rawBuffer.baseAddress,
                false,
                nil,
                &createdKeychain
            )
        }
        guard createStatus == errSecSuccess, let keychain = createdKeychain else {
            try? FileManager.default.removeItem(at: keychainURL)
            return nil
        }

        let importOptions: [String: Any] = [
            kSecImportExportPassphrase as String: passphrase,
            kSecImportExportKeychain as String: keychain,
        ]
        var rawItems: CFArray?
        let importStatus = SecPKCS12Import(p12Data as CFData, importOptions as CFDictionary, &rawItems)
        guard importStatus == errSecSuccess,
              let items = rawItems as? [[String: Any]],
              let first = items.first,
              let rawIdentity = first[kSecImportItemIdentity as String],
              CFGetTypeID(rawIdentity as CFTypeRef) == SecIdentityGetTypeID()
        else {
            SecKeychainDelete(keychain)
            try? FileManager.default.removeItem(at: keychainURL)
            return nil
        }
        let identity = rawIdentity as! SecIdentity
        let fingerprint = SHA256.hash(data: certDer).map { String(format: "%02x", $0) }.joined()
        return TlsIdentity(identity: identity, fingerprint: fingerprint, keychain: keychain, keychainURL: keychainURL)
    }

    private static func generate(in dir: URL, p12URL: URL, certDerURL: URL, passURL: URL) -> Bool {
        let fm = FileManager.default
        let staging = dir.appendingPathComponent("tmp-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        } catch {
            return false
        }

        let keyURL = staging.appendingPathComponent("key.pem")
        let certPemURL = staging.appendingPathComponent("cert.pem")
        let newCertDerURL = staging.appendingPathComponent("cert.der")
        let newP12URL = staging.appendingPathComponent("identity.p12")
        let newPassURL = staging.appendingPathComponent("passphrase")
        let passphrase = randomHex(bytes: 16)

        // Use stock /usr/bin/openssl (LibreSSL) so PKCS#12 uses macOS Keychain-compatible encryption without -legacy.
        guard runOpenSSL(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", keyURL.path]),
              runOpenSSL(["req", "-new", "-x509", "-key", keyURL.path, "-sha256", "-days", "3650",
                          "-subj", "/CN=ScreenHub", "-out", certPemURL.path]),
              runOpenSSL(["x509", "-in", certPemURL.path, "-outform", "DER", "-out", newCertDerURL.path]),
              runOpenSSL(["pkcs12", "-export", "-inkey", keyURL.path, "-in", certPemURL.path,
                          "-passout", "pass:\(passphrase)", "-out", newP12URL.path])
        else { return false }

        do {
            try Data(passphrase.utf8).write(to: newPassURL, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: newCertDerURL.path)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: newP12URL.path)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: newPassURL.path)
            try replaceItem(at: certDerURL, with: newCertDerURL)
            try replaceItem(at: p12URL, with: newP12URL)
            try replaceItem(at: passURL, with: newPassURL)
            return true
        } catch {
            return false
        }
    }

    private static func replaceItem(at destination: URL, with source: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: source, to: destination)
    }

    private static func runOpenSSL(_ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }
}
