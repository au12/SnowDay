import Foundation

/// A folder on local storage that behaves like a share. Tests and the simulator use it, and so can
/// anything else that speaks plain files.
public final class LocalShareClient: ShareClient, @unchecked Sendable {
    public let root: URL
    private let fm = FileManager.default

    public init(root: URL) {
        self.root = root.standardizedFileURL
    }

    private func url(_ path: String) throws -> URL {
        if SharePath.escapes(path) { throw ShareError.accessDenied(path) }
        let clean = SharePath.normalize(path)
        return clean.isEmpty ? root : root.appendingPathComponent(clean)
    }

    private func entry(_ url: URL, path: String) throws -> ShareEntry {
        guard let attrs = try? fm.attributesOfItem(atPath: url.path) else { throw ShareError.notFound(path) }
        let isDir = (attrs[.type] as? FileAttributeType) == .typeDirectory
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        return ShareEntry(path: SharePath.normalize(path), isDirectory: isDir, size: isDir ? 0 : size,
                          modified: attrs[.modificationDate] as? Date)
    }

    public func list(_ path: String) async throws -> [ShareEntry] {
        let dir = try url(path)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { throw ShareError.notFound(path) }
        let names = try fm.contentsOfDirectory(atPath: dir.path)
        return try names.map { try entry(dir.appendingPathComponent($0), path: SharePath.join(path, $0)) }
    }

    public func stat(_ path: String) async throws -> ShareEntry {
        try entry(try url(path), path: path)
    }

    public func read(_ path: String, offset: Int64, length: Int) async throws -> Data {
        let u = try url(path)
        guard let handle = try? FileHandle(forReadingFrom: u) else { throw ShareError.notFound(path) }
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(offset))
        return try handle.read(upToCount: length) ?? Data()
    }

    public func write(_ path: String, data: Data) async throws {
        let u = try url(path)
        guard fm.fileExists(atPath: u.deletingLastPathComponent().path) else { throw ShareError.notFound(SharePath.parent(path)) }
        do { try data.write(to: u) } catch { throw LocalShareClient.map(error, path) }
    }

    public func move(_ from: String, to: String) async throws {
        let a = try url(from), b = try url(to)
        guard fm.fileExists(atPath: a.path) else { throw ShareError.notFound(from) }
        if fm.fileExists(atPath: b.path) { throw ShareError.alreadyExists(to) }
        do { try fm.moveItem(at: a, to: b) } catch { throw LocalShareClient.map(error, from) }
    }

    public func remove(_ path: String) async throws {
        let u = try url(path)
        guard fm.fileExists(atPath: u.path) else { throw ShareError.notFound(path) }
        do { try fm.removeItem(at: u) } catch { throw LocalShareClient.map(error, path) }
    }

    public func makeDirectory(_ path: String) async throws {
        do { try fm.createDirectory(at: try url(path), withIntermediateDirectories: true) } catch { throw LocalShareClient.map(error, path) }
    }

    public func freeSpace() async throws -> Int64? {
        let attrs = try? fm.attributesOfFileSystem(forPath: root.path)
        return (attrs?[.systemFreeSize] as? NSNumber)?.int64Value
    }

    static func map(_ error: Error, _ path: String) -> ShareError {
        if let e = error as? ShareError { return e }
        let ns = error as NSError
        let code = (ns.userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? ns.code
        switch Int32(truncatingIfNeeded: code) {
        case ENOSPC: return .diskFull
        case EROFS: return .readOnly
        case EACCES, EPERM: return .accessDenied(path)
        case ENOENT: return .notFound(path)
        default: break
        }
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case 640: return .diskFull            // NSFileWriteOutOfSpaceError
            case 642: return .readOnly            // NSFileWriteVolumeReadOnlyError
            case 513, 257: return .accessDenied(path)
            case 4, 260: return .notFound(path)
            default: break
            }
        }
        return .other(ns.localizedDescription)
    }
}
