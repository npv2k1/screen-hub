import Darwin
import Foundation
import ScreenHubCore

enum LanAddress {
    /// Returns the best active IPv4 LAN address for displaying in the pairing QR code.
    static func current() -> String? {
        var firstAddress: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&firstAddress) == 0, let head = firstAddress else { return nil }
        defer { freeifaddrs(head) }

        var candidates: [(interface: String, address: String)] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = head
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                  let addrPtr = current.pointee.ifa_addr,
                  addrPtr.pointee.sa_family == UInt8(AF_INET)
            else { continue }

            var sin = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &sin.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            let name = String(cString: current.pointee.ifa_name)
            let ip = String(cString: buffer)
            candidates.append((interface: name, address: ip))
        }
        return PairingInfo.selectLanAddress(candidates)
    }

    static func computerName() -> String {
        Foundation.Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    }
}
