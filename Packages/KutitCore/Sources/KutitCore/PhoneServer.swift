import Foundation
import Network
import os

/// A small web server on this device, for speakers that fetch their songs themselves. It serves
/// only what was added to it, each under an address nobody can guess, and signs in to where the
/// song really is on the speaker's behalf, so no key or token ever leaves the device.
public actor PhoneServer {
    /// Some bytes of a file from `offset` on, at most `length` unless the source cannot cut,
    /// and the size of the whole file.
    public typealias Reader = @Sendable (_ offset: Int64, _ length: Int) async throws -> (data: Data, total: Int64)

    private struct File: Sendable {
        var mimeType: String
        var read: Reader
    }

    private static let chunk = 512 * 1024

    private var files: [String: File] = [:]
    private var listener: NWListener?
    private var listening = false
    private var port: NWEndpoint.Port = .any
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private let queue = DispatchQueue(label: "PhoneServer")

    public init() {}

    /// Starts, or starts again on the same port after the system has closed it. Returns the port.
    @discardableResult
    public func start() async throws -> UInt16 {
        if listening, let listener, let port = listener.port { return port.rawValue }
        listener?.cancel()
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.prohibitedInterfaceTypes = [.cellular]
        let listener = try NWListener(using: parameters, on: port)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            Task { await self?.accept(connection) }
        }
        let resumed = OSAllocatedUnfairLock(initialState: false)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            listener.stateUpdateHandler = { [weak self] state in
                let outcome: Result<Void, any Error>
                switch state {
                case .ready: outcome = .success(())
                case .failed(let error), .waiting(let error): outcome = .failure(error)
                case .cancelled: outcome = .failure(CancellationError())
                default: return
                }
                if case .failure = outcome { Task { await self?.lost(listener) } }
                let first = resumed.withLock { done in defer { done = true }; return !done }
                if first { continuation.resume(with: outcome) }
            }
            listener.start(queue: queue)
        }
        listening = true
        port = listener.port ?? .any
        return port.rawValue
    }

    /// The address under which `host` serves a file. Call `start` first.
    public func add(fileName: String, host: String, read: @escaping Reader) -> URL? {
        guard port != .any else { return nil }
        let token = UUID().uuidString
        let kind = (fileName as NSString).pathExtension.lowercased()
        files[token] = File(mimeType: AVTransport.mimeType(kind), read: read)
        // Only the ending of the name is of use to a speaker.
        return URL(string: "http://\(host):\(port.rawValue)/\(token)/track" + (kind.isEmpty ? "" : ".\(kind)"))
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        listening = false
        files = [:]
        for connection in connections.values { connection.cancel() }
        connections = [:]
    }

    private func lost(_ old: NWListener) {
        if old === listener { listening = false }
    }

    // MARK: - Sources

    public static func reader(file url: URL) -> Reader {
        { offset, length in
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let total = try handle.seekToEnd()
            try handle.seek(toOffset: UInt64(offset))
            return (try handle.read(upToCount: length) ?? Data(), Int64(total))
        }
    }

    /// Reads a remote file in ranges. `request` is asked every time, so a token can be renewed.
    public static func reader(request: @escaping @Sendable () async throws -> URLRequest,
                              session: URLSession = URLSession(configuration: .ephemeral)) -> Reader {
        { offset, length in
            var ranged = try await request()
            ranged.setValue("bytes=\(offset)-\(offset + Int64(length) - 1)", forHTTPHeaderField: "Range")
            let (data, response) = try await session.data(for: ranged)
            let http = response as? HTTPURLResponse
            if http?.statusCode == 206,
               let total = http?.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last
                .flatMap({ Int64($0) }) {
                return (data, total)
            }
            // A source that ignores ranges sends the whole file.
            if http?.statusCode == 200, offset == 0 { return (data, Int64(data.count)) }
            throw URLError(.badServerResponse)
        }
    }

    // MARK: - HTTP

    struct Request: Equatable {
        var method: String
        var token: String
        /// First and last byte asked for; a negative first counts from the end.
        var range: (first: Int64, last: Int64?)?

        static func == (a: Request, b: Request) -> Bool {
            a.method == b.method && a.token == b.token
                && a.range?.first == b.range?.first && a.range?.last == b.range?.last
        }
    }

    static func parse(_ head: String) -> Request? {
        let lines = head.components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count == 3, let token = start[1].split(separator: "/").first else { return nil }
        var request = Request(method: String(start[0]), token: String(token))
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].lowercased() == "range" else { continue }
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            guard value.hasPrefix("bytes="), !value.contains(",") else { continue }
            let ends = value.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
            guard ends.count == 2 else { continue }
            if ends[0].isEmpty, let count = Int64(ends[1]), count > 0 {
                request.range = (-count, nil)
            } else if let first = Int64(ends[0]), first >= 0 {
                request.range = (first, Int64(ends[1]))
            }
        }
        return request
    }

    private func accept(_ connection: NWConnection) {
        guard listener != nil, connections.count < 16 else { return connection.cancel() }
        connections[ObjectIdentifier(connection)] = connection
        connection.start(queue: queue)
        Task {
            await serve(connection)
            connection.cancel()
            connections[ObjectIdentifier(connection)] = nil
        }
    }

    private func serve(_ connection: NWConnection) async {
        // A speaker that says nothing does not keep its place.
        let patience = Task {
            try await Task.sleep(for: .seconds(20))
            connection.cancel()
        }
        var head = Data()
        while head.range(of: Data("\r\n\r\n".utf8)) == nil {
            guard head.count < 16 * 1024, let more = await Self.receive(connection) else { return patience.cancel() }
            head += more
        }
        patience.cancel()
        guard let request = Self.parse(String(decoding: head, as: UTF8.self)),
              ["GET", "HEAD"].contains(request.method), let file = files[request.token] else {
            await Self.send(connection, Self.head("404 Not Found", ["Content-Length": "0"]))
            return
        }
        do {
            var first = request.range?.first ?? 0
            if first < 0 { first = max(0, try await file.read(0, 1).total + first) }
            let wanted = request.range?.last.map { max(0, $0 - first + 1) } ?? Int64.max
            var (data, total) = try await file.read(first, Int(min(Int64(Self.chunk), max(1, wanted))))
            guard first < total else {
                await Self.send(connection, Self.head("416 Range Not Satisfiable",
                                                      ["Content-Range": "bytes */\(total)", "Content-Length": "0"]))
                return
            }
            var remaining = min(wanted, total - first)
            var headers = [
                "Content-Type": file.mimeType,
                "Content-Length": String(remaining),
                "Accept-Ranges": "bytes",
                "Access-Control-Allow-Origin": "*",
                "transferMode.dlna.org": "Streaming",
                "contentFeatures.dlna.org": "DLNA.ORG_OP=01;DLNA.ORG_FLAGS=01700000000000000000000000000000",
            ]
            if request.range != nil {
                headers["Content-Range"] = "bytes \(first)-\(first + remaining - 1)/\(total)"
            }
            let status = request.range == nil ? "200 OK" : "206 Partial Content"
            guard await Self.send(connection, Self.head(status, headers)), request.method == "GET" else { return }
            var offset = first
            while remaining > 0, !data.isEmpty {
                let part = data.prefix(Int(min(Int64(data.count), remaining)))
                guard await Self.send(connection, Data(part)) else { return }
                offset += Int64(part.count)
                remaining -= Int64(part.count)
                if remaining > 0 { data = try await file.read(offset, Int(min(Int64(Self.chunk), remaining))).data }
            }
        } catch {
            // Before the head was sent this tells the speaker why; after, the short body does.
            await Self.send(connection, Self.head("502 Bad Gateway", ["Content-Length": "0"]))
        }
    }

    private static func head(_ status: String, _ headers: [String: String]) -> Data {
        let lines = headers.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)\r\n" }.joined()
        return Data("HTTP/1.1 \(status)\r\n\(lines)Connection: close\r\n\r\n".utf8)
    }

    private static func receive(_ connection: NWConnection) async -> Data? {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                continuation.resume(returning: data?.isEmpty == false ? data : nil)
            }
        }
    }

    /// Waits until the bytes are taken, so that a file is read no faster than it is sent.
    @discardableResult
    private static func send(_ connection: NWConnection, _ data: Data) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { continuation.resume(returning: $0 == nil) })
        }
    }

    // MARK: - This device's address

    /// The IPv4 address on Wi-Fi; nil without it.
    public static func wifiAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let interface = entry?.pointee, let address = interface.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: interface.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            return String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        return nil
    }
}
