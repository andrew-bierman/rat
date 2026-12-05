#if os(macOS)
import Darwin
import Foundation

struct OwnerSocket: Sendable {
    struct Stamp: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let birthSeconds: Int
        let birthNanoseconds: Int
    }

    private let path: String
    private let pinned: Stamp

    init(directory: String) throws {
        try Self.requirePrivateDirectory(directory)
        path = directory + "/sock"
        try Self.checkPathLength(path)
        pinned = try Self.stamp(path)
    }

    static func requirePrivateDirectory(_ path: String) throws {
        var entry = stat()
        guard lstat(path, &entry) == 0, entry.st_mode & S_IFMT == S_IFDIR,
              entry.st_uid == geteuid(), entry.st_mode & 0o077 == 0 else { throw OwnerError.unavailable }
    }

    static func stamp(_ path: String) throws -> Stamp {
        var entry = stat()
        guard lstat(path, &entry) == 0, entry.st_mode & S_IFMT == S_IFSOCK,
              entry.st_uid == geteuid() else { throw OwnerError.unavailable }
        return Stamp(device: entry.st_dev, inode: entry.st_ino,
                     birthSeconds: entry.st_birthtimespec.tv_sec, birthNanoseconds: entry.st_birthtimespec.tv_nsec)
    }

    static func checkPathLength(_ path: String) throws {
        guard path.utf8CString.count <= MemoryLayout.size(ofValue: sockaddr_un().sun_path)
        else { throw OwnerError.configuration }
    }

    func request<Input: Encodable, Output: Decodable>(_ input: Input) throws -> Output {
        try exchange(JSONEncoder().encode(input), replySeconds: 15)
    }

    func exchange<Output: Decodable>(_ data: Data, replySeconds: Int) throws -> Output {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw OwnerError.unavailable }
        defer { close(fd) }

        var noSignal: Int32 = 1
        var readTimeout = timeval(tv_sec: replySeconds, tv_usec: 0)
        var writeTimeout = timeval(tv_sec: 2, tv_usec: 0)
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout.size(ofValue: noSignal))) == 0,
              setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &readTimeout, socklen_t(MemoryLayout.size(ofValue: readTimeout))) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &writeTimeout, socklen_t(MemoryLayout.size(ofValue: writeTimeout))) == 0
        else { throw OwnerError.unavailable }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        address.sun_len = UInt8(length)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8CString.map { UInt8(bitPattern: $0) }) }
        guard try Self.stamp(path) == pinned else { throw OwnerError.mismatch }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, length) }
        }
        guard connected == 0 else { throw OwnerError.unavailable }
        // Pin discovery and every subsequent request to the same listener.
        // If a replacement raced connect, close the connection before sending any bytes.
        guard try Self.stamp(path) == pinned else { throw OwnerError.mismatch }

        try data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = send(fd, bytes.baseAddress?.advanced(by: sent), bytes.count - sent, 0)
                guard count > 0 else { throw OwnerError.unavailable }
                sent += count
            }
        }
        guard shutdown(fd, SHUT_WR) == 0 else { throw OwnerError.unavailable }
        var reply = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            let count = recv(fd, &buffer, buffer.count, 0)
            guard count >= 0 else { throw OwnerError.unavailable }
            if count == 0 { break }
            guard reply.count + count <= 16 * 1024 * 1024 else { throw OwnerError.invalidReply }
            reply.append(contentsOf: buffer.prefix(count))
        }
        guard !reply.isEmpty else { throw OwnerError.unavailable }
        let envelope: Envelope<Output>
        do { envelope = try JSONDecoder().decode(Envelope<Output>.self, from: reply) }
        catch { throw OwnerError.invalidReply }
        if let result = envelope.result, envelope.error == nil { return result }
        if let error = envelope.error, envelope.result == nil {
            switch error {
            case "Invalid ACP attachment": throw OwnerError.invalidAttachment
            case "Invalid ACP prompt": throw OwnerError.invalidPrompt
            case "Agent does not support prompt images": throw OwnerError.promptImagesUnavailable
            case "Agent does not support embedded file context": throw OwnerError.embeddedContextUnavailable
            case "ACP turn cancelled": throw OwnerError.cancelled
            case "Unknown live turn": throw OwnerError.expiredTurn
            case let message where message.hasPrefix("unknown variant `events`, expected "):
                throw OwnerError.interactionsUnavailable
            default: throw OwnerError.rejected
            }
        }
        throw OwnerError.invalidReply
    }

    private struct Envelope<Output: Decodable>: Decodable {
        let result: Output?
        let error: String?
    }
}
#endif
