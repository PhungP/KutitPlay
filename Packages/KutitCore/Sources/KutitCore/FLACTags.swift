import Foundation

/// Reads VORBIS_COMMENT and PICTURE blocks. Apple's frameworks do not expose them reliably.
/// Every length comes from the file, so each read is bounds-checked.
enum FLACTags {
    struct Result {
        var comments: [String: String] = [:]
        var picture: Data?
    }

    static func read(_ url: URL) throws -> Result {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try read { offset, count in
            try file.seek(toOffset: UInt64(offset))
            return try file.read(upToCount: count)
        }
    }

    /// `at` returns up to `count` bytes from `offset`.
    static func read(at: (_ offset: Int64, _ count: Int) throws -> Data?) throws -> Result {
        var offset: Int64 = 0
        func bytes(_ count: Int) throws -> Data? {
            guard let data = try at(offset, count), data.count == count else { return nil }
            offset += Int64(count)
            return data
        }

        var result = Result()
        guard var magic = try bytes(4) else { return result }
        // Some taggers put an ID3v2 block in front of the FLAC stream.
        if magic.prefix(3) == Data("ID3".utf8) {
            guard let rest = try bytes(6) else { return result }
            let size = rest.suffix(4).reduce(0) { $0 << 7 | Int($1 & 0x7F) }
            offset = Int64(10 + size)
            guard let next = try bytes(4) else { return result }
            magic = next
        }
        guard magic == Data("fLaC".utf8) else { return result }

        var isLast = false
        var isFrontCover = false
        while !isLast {
            guard let header = try bytes(4) else { break }
            let h = [UInt8](header)
            isLast = h[0] & 0x80 != 0
            let type = h[0] & 0x7F
            let length = Int(h[1]) << 16 | Int(h[2]) << 8 | Int(h[3])
            if type == 4 || (type == 6 && !isFrontCover) {
                guard let body = try bytes(length) else { break }
                if type == 4 {
                    result.comments = comments(body)
                } else if let picture = picture(body) {
                    result.picture = picture.data
                    isFrontCover = picture.type == 3
                }
            } else {
                offset += Int64(length)
            }
        }
        return result
    }

    private struct Cursor {
        let data: Data
        var offset = 0

        mutating func take(_ count: Int) -> Data? {
            guard count >= 0, count <= data.count - offset else { return nil }
            let start = data.startIndex + offset
            offset += count
            return data[start..<start + count]
        }

        mutating func number(bigEndian: Bool) -> Int? {
            guard let bytes = take(4) else { return nil }
            let ordered = bigEndian ? Array(bytes) : bytes.reversed()
            return ordered.reduce(0) { $0 << 8 | Int($1) }
        }
    }

    /// Keys are upper-cased; repeated keys are joined.
    private static func comments(_ data: Data) -> [String: String] {
        var cursor = Cursor(data: data)
        var result: [String: String] = [:]
        guard let vendor = cursor.number(bigEndian: false), cursor.take(vendor) != nil,
              let count = cursor.number(bigEndian: false) else { return result }
        for _ in 0..<count {
            guard let length = cursor.number(bigEndian: false), let raw = cursor.take(length) else { break }
            let text = String(decoding: raw, as: UTF8.self)
            guard let equals = text.firstIndex(of: "=") else { continue }
            let key = text[..<equals].uppercased()
            let value = String(text[text.index(after: equals)...])
            guard !value.isEmpty else { continue }
            result[key] = result[key].map { "\($0); \(value)" } ?? value
        }
        return result
    }

    private static func picture(_ data: Data) -> (type: Int, data: Data)? {
        var cursor = Cursor(data: data)
        guard let type = cursor.number(bigEndian: true),
              let mime = cursor.number(bigEndian: true), cursor.take(mime) != nil,
              let description = cursor.number(bigEndian: true), cursor.take(description) != nil,
              cursor.take(16) != nil,  // width, height, depth, colours
              let length = cursor.number(bigEndian: true), let image = cursor.take(length) else { return nil }
        return (type, Data(image))
    }
}
