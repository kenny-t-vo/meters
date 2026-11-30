import Darwin
import Foundation

enum StateFile {
    static func withWriteLock<Result>(for file: URL, _ update: () -> Result) -> Result? {
        let directory = file.deletingLastPathComponent()
        guard (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])) != nil else { return nil }
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            if errno != EINTR { return nil }
        }
        return update()
    }

    static func replace(_ file: URL, with data: Data) {
        var temporary = Array((file.path + ".XXXXXX").utf8CString)
        let fd = mkstemp(&temporary)
        guard fd >= 0 else { return }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { unlink(temporary) }
        guard fchmod(fd, 0o600) == 0, (try? handle.write(contentsOf: data)) != nil,
              (try? handle.close()) != nil else { return }
        rename(temporary, file.path)
    }
}
