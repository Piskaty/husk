import Foundation
import Darwin

/// A path exclusion also disqualifies a parent that would carry it to Trash.
public struct PathExclusions: Sendable {
    private let paths: [String]
    public init(_ excluded: [String]) {
        paths = excluded.map { SafetyInspector.platformPath(URL(fileURLWithPath: $0)).lowercased() }
    }

    var isEmpty: Bool { paths.isEmpty }

    func contains(_ url: URL) -> Bool {
        let path = SafetyInspector.platformPath(url).lowercased()
        return paths.contains { $0 == "/" || path == $0 || path.hasPrefix($0 + "/") }
    }

    public func overlaps(_ url: URL) -> Bool {
        let path = SafetyInspector.platformPath(url).lowercased()
        return contains(url) || paths.contains { $0.hasPrefix(path + "/") }
    }
}

/// In-memory review snapshot. Directory enumeration order can change between passes.
/// Hasher is process-seeded. A persisted scan can never authorize a later execution.
struct FileInspection: Codable, Equatable, Sendable {
    var fingerprint = 0
    var linkedFiles: [String: Int64] = [:]
    var complete = true

    mutating func inspect(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0,
              [S_IFDIR, S_IFREG].contains(info.st_mode & S_IFMT) else {
            complete = false
            return false
        }
        var hash = Hasher()
        hash.combine(url.path)
        hash.combine(info.st_dev)
        hash.combine(info.st_ino)
        hash.combine(info.st_size)
        hash.combine(info.st_mtimespec.tv_sec)
        hash.combine(info.st_mtimespec.tv_nsec)
        hash.combine(info.st_ctimespec.tv_sec)
        hash.combine(info.st_ctimespec.tv_nsec)
        fingerprint ^= hash.finalize()
        return true
    }
}
