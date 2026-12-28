import Darwin
import Foundation

/// Disposable storage on the destination volume. A process exit before cleanup
/// leaves work in the system's temporary area, never in the Models folder.
struct ModelDownloadStage {
    let root: URL
    private var owned: [(url: URL, identity: stat)] = []

    init(for directory: URL) throws {
        let temporary = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                     appropriateFor: directory, create: true)
        // Foundation shortens /private/var back to /var, a symlink O_NOFOLLOW_ANY must reject.
        guard let physical = realpath(temporary.path, nil) else { throw ModelStoreError.packageConflict }
        defer { free(physical) }
        root = URL(fileURLWithPath: String(cString: physical), isDirectory: true)
        try remember(root, type: S_IFDIR)
    }

    mutating func createDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        try remember(url, type: S_IFDIR)
    }

    /// A failed transfer may be a name collision. Only a successful download
    /// gives us ownership of the regular file it placed at the destination.
    mutating func didDownload(to url: URL) throws {
        try remember(url, type: S_IFREG)
    }

    private mutating func remember(_ url: URL, type: mode_t) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == type else {
            throw ModelStoreError.packageConflict
        }
        owned.append((url, info))
    }

    /// Work backwards, so a directory is removed only if it is now empty.
    /// Don't follow a redirected parent or unlink an entry that changed hands.
    func cleanup() {
        for (url, saved) in owned.reversed() {
            let parent = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY)
            guard parent >= 0 else { continue }
            defer { close(parent) }
            let name = url.lastPathComponent
            var current = stat()
            guard fstatat(parent, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
                  current.st_dev == saved.st_dev, current.st_ino == saved.st_ino,
                  current.st_mode == saved.st_mode else { continue }
            if saved.st_mode & S_IFMT == S_IFDIR {
                _ = unlinkat(parent, name, AT_REMOVEDIR)
            } else if current.st_size == saved.st_size,
                      current.st_ctimespec.tv_sec == saved.st_ctimespec.tv_sec,
                      current.st_ctimespec.tv_nsec == saved.st_ctimespec.tv_nsec {
                _ = unlinkat(parent, name, 0)
            }
        }
    }
}
