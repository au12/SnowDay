// Snow Day: reads 7z archives held in memory, for cartridge games. Disc games in 7z are refused at scan time:
// unpacking a whole disc would need it all in memory at once.
// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import CSevenZip

public final class SevenZipReader {
    public struct Entry: Equatable, Sendable {
        public var index: UInt32
        public var name: String
        public var size: Int
    }

    public enum SevenZipError: Error, Equatable {
        case notAnArchive(code: Int32)
        case unpackFailed(code: Int32)
        case tooLarge
    }

    /// Cartridges top out well below this; anything bigger isn't a cartridge.
    public static let maxEntrySize = 256 << 20

    public let entries: [Entry]
    private let data: Data
    private let base: UnsafeMutableRawPointer
    private let handle: OpaquePointer

    public init(_ data: Data) throws {
        // The decoder reads from this copy for as long as the reader lives.
        self.data = data
        base = UnsafeMutableRawPointer.allocate(byteCount: max(data.count, 1), alignment: 16)
        data.copyBytes(to: base.assumingMemoryBound(to: UInt8.self), count: data.count)
        var error: Int32 = 0
        guard let h = sz_open(base.assumingMemoryBound(to: UInt8.self), data.count, &error) else {
            base.deallocate()
            throw SevenZipError.notAnArchive(code: error)
        }
        handle = h
        var list: [Entry] = []
        var buffer = [CChar](repeating: 0, count: 1024)
        for i in 0..<sz_count(h) where sz_is_dir(h, i) == 0 {
            let needed = sz_name(h, i, &buffer, buffer.count)
            if needed >= buffer.count {
                buffer = [CChar](repeating: 0, count: needed + 1)
                _ = sz_name(h, i, &buffer, buffer.count)
            }
            list.append(Entry(index: i, name: String(cString: buffer), size: Int(sz_size(h, i))))
        }
        entries = list
    }

    deinit {
        sz_close(handle)
        base.deallocate()
    }

    /// The first entry whose extension is one of `extensions`, or the largest entry if none match.
    public func firstEntry(withExtensions extensions: [String]) -> Entry? {
        entries.filter { extensions.contains(SharePath.ext($0.name)) }.max { $0.size < $1.size }
    }

    public func extract(_ entry: Entry) throws -> Data {
        guard entry.size <= SevenZipReader.maxEntrySize else { throw SevenZipError.tooLarge }
        var out: UnsafeMutablePointer<UInt8>?
        var size = 0
        let code = sz_extract(handle, entry.index, &out, &size)
        guard code == 0, let out else { throw SevenZipError.unpackFailed(code: code) }
        defer { sz_free(out) }
        return Data(bytes: out, count: size)
    }
}
