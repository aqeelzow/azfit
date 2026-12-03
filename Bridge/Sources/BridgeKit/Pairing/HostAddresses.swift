import Darwin
import Foundation

/// Every way a phone might reach this Mac, for the pairing code: the Bonjour host name, then each IPv4 address on an
/// interface that is up (Wi-Fi, Ethernet, and Tailscale's 100.x address, so the phone works away from home too).
public enum HostAddresses {
    public static func current(hostName: String = ProcessInfo.processInfo.hostName) -> [String] {
        var found: [String] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&list) == 0, let first = list {
            defer { freeifaddrs(list) }
            for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
                let entry = pointer.pointee
                guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                    entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0
                else { continue }
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                guard
                    getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST)
                        == 0
                else { continue }
                found.append(String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
            }
        }
        return usable([hostName] + found)
    }

    /// Drops blanks, duplicates and link-local (169.254.x) addresses, keeping order.
    static func usable(_ hosts: [String]) -> [String] {
        var seen = Set<String>()
        return hosts.filter { !$0.isEmpty && !$0.hasPrefix("169.254.") && seen.insert($0).inserted }
    }
}
