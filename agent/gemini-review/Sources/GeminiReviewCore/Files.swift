import CryptoKit
import Foundation

/// Identity of one directory. A copy, a move or a replacement at the same
/// path gives a different mark.
struct DirectoryMark: Codable, Equatable {
    var path: String
    var device: Int64
    var inode: UInt64
    var bornSeconds: Int64
    var bornNanoseconds: Int64

    /// Ignores the path, which a move changes, and the device number, which
    /// a restart can change.
    func isSameFolder(as other: DirectoryMark) -> Bool {
        inode == other.inode && bornSeconds == other.bornSeconds
            && bornNanoseconds == other.bornNanoseconds
    }
}

enum Files {
    /// Accepts only a private, local directory of this user whose path has
    /// no symlink.
    static func mark(_ path: String) throws -> DirectoryMark {
        var info = stat()
        var volume = statfs()
        guard try realPath(path) == path, lstat(path, &info) == 0,
              info.st_mode & S_IFMT == S_IFDIR
        else { throw Failure(.state, "not a real directory: \(path)") }
        guard info.st_uid == getuid(), info.st_mode & 0o077 == 0 else {
            throw Failure(.state, "not private to this user: \(path)")
        }
        guard statfs(path, &volume) == 0,
              volume.f_flags & UInt32(MNT_LOCAL) != 0
        else { throw Failure(.state, "not on a local volume: \(path)") }
        return DirectoryMark(
            path: path, device: Int64(info.st_dev), inode: info.st_ino,
            bornSeconds: Int64(info.st_birthtimespec.tv_sec),
            bornNanoseconds: Int64(info.st_birthtimespec.tv_nsec))
    }

    /// Foundation's resolver drops /private, which then looks like a symlink
    /// to O_NOFOLLOW_ANY, so use realpath(3).
    static func realPath(_ path: String) throws -> String {
        guard let found = realpath(path, nil) else {
            throw Failure(.io, "cannot resolve \(path)")
        }
        defer { free(found) }
        return String(cString: found)
    }

    /// From the system, so TMPDIR cannot change it.
    static func userTemporaryDirectory() throws -> String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count) > 0
        else { throw Failure(.io, "no user temporary directory") }
        return String(cString: buffer)
    }

    static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    /// Reads a regular file with no symlink anywhere in its path.
    /// Returns nil if the file does not exist.
    static func read(
        _ path: String, limit: Int, singleLink: Bool = false
    ) throws -> Data? {
        // O_NONBLOCK keeps a planted FIFO from hanging the open.
        let file = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK)
        if file < 0 {
            if errno == ENOENT { return nil }
            throw Failure(.io, "cannot safely open \(path): "
                + String(cString: strerror(errno)))
        }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG
        else { throw Failure(.io, "not a regular file: \(path)") }
        guard !singleLink || info.st_nlink == 1 else {
            throw Failure(.io, "file has extra hard links: \(path)")
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = Darwin.read(file, &buffer, buffer.count)
            if count == 0 { return data }
            guard count > 0 else {
                throw Failure(.io, "cannot read \(path)")
            }
            data.append(contentsOf: buffer[..<count])
            guard data.count <= limit else {
                throw Failure(.io, "file exceeds \(limit) bytes: \(path)")
            }
        }
    }

    static func makeDirectory(_ path: String) throws {
        guard mkdir(path, 0o700) == 0 else {
            throw Failure(.io, "cannot create \(path): "
                + String(cString: strerror(errno)))
        }
    }

    /// Moves exactly the marked directory in one step. Never overwrites.
    static func move(
        _ path: String, to target: String, _ expected: DirectoryMark
    ) throws {
        guard try mark(path).isSameFolder(as: expected) else {
            throw Failure(.state, "not the prepared folder: \(path)")
        }
        guard renamex_np(path, target, UInt32(RENAME_EXCL)) == 0 else {
            throw Failure(.io, "cannot move \(path) to \(target): "
                + String(cString: strerror(errno)))
        }
        guard try mark(target).isSameFolder(as: expected) else {
            throw Failure(.state, "the folder changed during the move: "
                + target)
        }
    }

    static func write(_ data: Data, to path: String) throws {
        do {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: path)
        } catch {
            throw Failure(.io, "cannot write \(path)")
        }
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Released when the value is destroyed or the process exits.
public final class FileLock {
    private let file: Int32

    public init(_ path: String) throws {
        file = open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw Failure(.io, "cannot open \(path)") }
        guard flock(file, LOCK_EX | LOCK_NB) == 0 else {
            close(file)
            throw Failure(.locked, "another gemini-review is running")
        }
    }

    deinit { close(file) }
}
