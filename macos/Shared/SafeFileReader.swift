import Darwin
import Foundation

public enum SafeFileReadError: LocalizedError, Equatable {
    case notFileURL
    case cannotOpen(code: Int32, message: String)
    case isDirectory
    case notRegularFile
    case exceedsLimit(maxBytes: Int)
    case readFailed(code: Int32, message: String)

    public var errorDescription: String? {
        switch self {
        case .notFileURL:
            return "Only local files can be opened."
        case .cannotOpen(_, let msg):
            return msg
        case .isDirectory:
            return "Cannot preview a folder. Choose a Markdown file."
        case .notRegularFile:
            return "Only regular files can be opened."
        case .exceedsLimit(let maxBytes):
            let mb = max(1, maxBytes / (1024 * 1024))
            return "File exceeds the \(mb) MB in-app preview limit."
        case .readFailed(_, let msg):
            return msg
        }
    }
}

public struct SafeFileReadResult: Equatable {
    public let data: Data
    public let truncated: Bool
}

public enum SafeFileReader {
    /// Opens a local file with `O_RDONLY | O_NONBLOCK | O_CLOEXEC`, validates on the opened
    /// descriptor via `fstat` that the target is a regular file (`S_IFREG`, rejecting directories,
    /// FIFOs/named pipes, sockets, and devices without blocking), and reads up to `maxBytes + 1`
    /// bytes from that exact descriptor (zero path-to-open TOCTOU). The extra sentinel byte
    /// deterministically detects truncation/oversize; the returned payload never exceeds `maxBytes`
    /// (trimmed back to a valid UTF-8 code-point boundary when `truncateIfLarger == true`).
    ///
    /// Symlink policy: symlinks are followed only when they resolve to a regular file; the
    /// regular-file validation and byte cap apply directly to the opened target descriptor.
    public static func readRegularFile(
        at url: URL,
        maxBytes: Int,
        truncateIfLarger: Bool
    ) throws -> SafeFileReadResult {
        guard url.isFileURL else {
            throw SafeFileReadError.notFileURL
        }
        let path = url.path
        let fd = path.withCString { cPath in
            Darwin.open(cPath, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        }
        if fd < 0 {
            let err = errno
            if err == EISDIR {
                throw SafeFileReadError.isDirectory
            }
            throw SafeFileReadError.cannotOpen(code: err, message: String(cString: strerror(err)))
        }
        defer { _ = Darwin.close(fd) }

        var st = stat()
        if Darwin.fstat(fd, &st) != 0 {
            let err = errno
            throw SafeFileReadError.readFailed(code: err, message: String(cString: strerror(err)))
        }
        let fileType = st.st_mode & S_IFMT
        if fileType == S_IFDIR {
            throw SafeFileReadError.isDirectory
        }
        if fileType != S_IFREG {
            throw SafeFileReadError.notRegularFile
        }
        if !truncateIfLarger && st.st_size > Int64(maxBytes) {
            throw SafeFileReadError.exceedsLimit(maxBytes: maxBytes)
        }

        let readLimit = maxBytes + 1
        var result = Data()
        let initialCap = min(readLimit, max(0, Int(min(st.st_size, Int64(readLimit)))))
        result.reserveCapacity(initialCap)
        var chunk = [UInt8](repeating: 0, count: 65536)

        while result.count < readLimit {
            let remaining = readLimit - result.count
            let toRead = min(chunk.count, remaining)
            let n = chunk.withUnsafeMutableBytes { buf -> ssize_t in
                guard let base = buf.baseAddress else { return -1 }
                return Darwin.read(fd, base, toRead)
            }
            if n > 0 {
                result.append(chunk, count: n)
            } else if n == 0 {
                break
            } else {
                let err = errno
                if err == EINTR {
                    continue
                }
                if err == EAGAIN || err == EWOULDBLOCK {
                    throw SafeFileReadError.notRegularFile
                }
                throw SafeFileReadError.readFailed(code: err, message: String(cString: strerror(err)))
            }
        }

        if result.count > maxBytes {
            if !truncateIfLarger {
                throw SafeFileReadError.exceedsLimit(maxBytes: maxBytes)
            }
            let nextByte = result[maxBytes]
            var trimmed = Data(result.prefix(maxBytes))
            // Trim only if the cut split a multi-byte UTF-8 sequence (next byte is continuation 10xxxxxx).
            if (nextByte & 0xC0) == 0x80 {
                while !trimmed.isEmpty, (trimmed.last! & 0xC0) == 0x80 {
                    trimmed.removeLast()
                }
                if let last = trimmed.last, last >= 0xC0 {
                    trimmed.removeLast()
                }
            }
            return SafeFileReadResult(data: trimmed, truncated: true)
        }

        return SafeFileReadResult(data: result, truncated: false)
    }
}
