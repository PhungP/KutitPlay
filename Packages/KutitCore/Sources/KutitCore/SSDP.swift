import Foundation

/// Finds UPnP devices by asking each address of the local network in turn. The usual multicast
/// search needs an entitlement Apple grants on request; a direct question does not.
public enum SSDP {
    public static let servers = "urn:schemas-upnp-org:service:ContentDirectory:1"
    public static let renderers = "urn:schemas-upnp-org:service:AVTransport:1"

    /// The device description addresses that answered. Blocks for `timeout`.
    public static func locations(hosts: [String], port: UInt16 = 1900, timeout: TimeInterval = 4,
                                 search: String = servers) -> [URL] {
        let socket = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        guard socket >= 0 else { return [] }
        defer { close(socket) }
        var wait = timeval(tv_sec: 0, tv_usec: 100_000)
        setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))

        let message = Array(("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\n"
            + "MX: 1\r\nST: \(search)\r\n\r\n").utf8)
        func ask() {
            for host in hosts {
                var address = sockaddr_in()
                address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = port.bigEndian
                guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else { continue }
                _ = withUnsafePointer(to: &address) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        sendto(socket, message, message.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }

        var found: [URL] = []
        var buffer = [UInt8](repeating: 0, count: 2048)
        let start = Date()
        var asked = 0
        while -start.timeIntervalSinceNow < timeout {
            // Twice: datagrams get lost.
            if asked == 0 || (asked == 1 && -start.timeIntervalSinceNow > timeout / 3) {
                ask()
                asked += 1
            }
            var sender = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &sender) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(socket, &buffer, buffer.count, 0, $0, &length)
                }
            }
            guard count > 0, let url = location(String(decoding: buffer[0..<count], as: UTF8.self)),
                  accepts(url, from: String(cString: inet_ntoa(sender.sin_addr)), asked: hosts),
                  !found.contains(url) else { continue }
            found.append(url)
        }
        return found
    }

    /// An answer may point at its sender or at another address that was asked, never outside:
    /// some networks have one device answer the search for another.
    static func accepts(_ url: URL, from sender: String, asked: [String]) -> Bool {
        guard let host = url.host() else { return false }
        return host == sender || asked.contains(host)
    }

    static func location(_ answer: String) -> URL? {
        for line in answer.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":"), line[..<colon].lowercased() == "location",
                  let url = URL(string: line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)),
                  UPnP.isWeb(url) else { continue }
            return url
        }
        return nil
    }

    /// The addresses of the Wi-Fi network, at most the 254 around this device.
    public static func localHosts() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var hosts: [String] = []
        for pointer in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let interface = pointer?.pointee, let address = interface.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: interface.ifa_name).hasPrefix("en"),
                  interface.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            let own = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }
            for last in UInt32(1)...254 {
                let value = (own & 0xFFFF_FF00) | last
                let host = "\(value >> 24).\(value >> 16 & 0xFF).\(value >> 8 & 0xFF).\(last)"
                if !hosts.contains(host) { hosts.append(host) }
            }
        }
        return hosts
    }
}
