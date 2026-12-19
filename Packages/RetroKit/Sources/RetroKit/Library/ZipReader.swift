import Foundation
#if canImport(Compression)
import Compression
#endif

/// Reads games out of .zip files held in memory. Enough of the format for ROM archives: stored and deflated
/// entries, no encryption, no Zip64.
public struct ZipReader {
    public struct Entry: Equatable, Sendable {
        public var name: String
        public var method: UInt16
        public var compressedSize: Int
        public var size: Int
        public var crc: UInt32
        var headerOffset: Int
    }

    public enum ZipError: Error, Equatable {
        case notAZip
        case unsupported(String)
        case damaged(String)
    }

    private let data: Data
    public let entries: [Entry]

    public init(_ data: Data) throws {
        self.data = data
        let bytes = [UInt8](data.suffix(min(data.count, 66_000)))
        let base = data.count - bytes.count
        guard let eocd = stride(from: bytes.count - 22, through: 0, by: -1).first(where: {
            bytes[$0] == 0x50 && bytes[$0 + 1] == 0x4B && bytes[$0 + 2] == 0x05 && bytes[$0 + 3] == 0x06
        }) else { throw ZipError.notAZip }
        func u16(_ a: [UInt8], _ o: Int) -> Int { Int(a[o]) | Int(a[o + 1]) << 8 }
        func u32(_ a: [UInt8], _ o: Int) -> Int { Int(a[o]) | Int(a[o + 1]) << 8 | Int(a[o + 2]) << 16 | Int(a[o + 3]) << 24 }
        let count = u16(bytes, eocd + 10)
        let dirSize = u32(bytes, eocd + 12)
        let dirOffset = u32(bytes, eocd + 16)
        guard dirOffset != 0xFFFF_FFFF, dirOffset + dirSize <= data.count else { throw ZipError.unsupported("This zip is too large (Zip64).") }
        _ = base
        let dir = [UInt8](data.subdata(in: dirOffset..<(dirOffset + dirSize)))
        var list: [Entry] = []
        var o = 0
        for _ in 0..<count {
            guard o + 46 <= dir.count, u32(dir, o) == 0x0201_4B50 else { throw ZipError.damaged("The zip's file list is damaged.") }
            let flags = u16(dir, o + 8)
            let method = UInt16(u16(dir, o + 10))
            let crc = UInt32(u32(dir, o + 16))
            let csize = u32(dir, o + 20), usize = u32(dir, o + 24)
            let nameLength = u16(dir, o + 28), extra = u16(dir, o + 30), comment = u16(dir, o + 32)
            let header = u32(dir, o + 42)
            guard o + 46 + nameLength <= dir.count else { throw ZipError.damaged("The zip's file list is damaged.") }
            let nameBytes = Array(dir[(o + 46)..<(o + 46 + nameLength)])
            let name = String(decoding: nameBytes, as: UTF8.self)
            if flags & 1 != 0 { throw ZipError.unsupported("This zip is password protected.") }
            if !name.hasSuffix("/") { list.append(Entry(name: name, method: method, compressedSize: csize, size: usize, crc: crc, headerOffset: header)) }
            o += 46 + nameLength + extra + comment
        }
        entries = list
    }

    /// The first entry whose extension is one of `extensions` (lower case, no dot), largest first.
    public func firstEntry(withExtensions extensions: [String]) -> Entry? {
        entries.filter { extensions.contains(SharePath.ext($0.name)) }.max { $0.size < $1.size }
    }

    public func extract(_ entry: Entry) throws -> Data {
        let h = entry.headerOffset
        guard h + 30 <= data.count else { throw ZipError.damaged("The zip is cut short.") }
        let head = [UInt8](data.subdata(in: h..<(h + 30)))
        guard head[0] == 0x50, head[1] == 0x4B, head[2] == 0x03, head[3] == 0x04 else { throw ZipError.damaged("The zip is damaged.") }
        let nameLength = Int(head[26]) | Int(head[27]) << 8
        let extra = Int(head[28]) | Int(head[29]) << 8
        let start = h + 30 + nameLength + extra
        guard start + entry.compressedSize <= data.count else { throw ZipError.damaged("The zip is cut short.") }
        let payload = data.subdata(in: start..<(start + entry.compressedSize))
        let out: Data
        switch entry.method {
        case 0: out = payload
        case 8:
            guard let inflated = ZipReader.inflate(payload, size: entry.size) else { throw ZipError.damaged("\(entry.name) couldn't be unpacked.") }
            out = inflated
        default: throw ZipError.unsupported("\(entry.name) uses a compression method this app doesn't read.")
        }
        guard out.count == entry.size, CRC32.checksum(out) == entry.crc else { throw ZipError.damaged("\(entry.name) is damaged inside the zip.") }
        return out
    }

    /// Raw DEFLATE. Uses the system's decoder on Apple platforms.
    static func inflate(_ payload: Data, size: Int) -> Data? {
        #if canImport(Compression)
        if size == 0 { return Data() }
        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { dst -> Int in
            payload.withUnsafeBytes { src -> Int in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size,
                                          src.bindMemory(to: UInt8.self).baseAddress!, payload.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written == size ? out : nil
        #else
        return nil
        #endif
    }
}
