import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// Answers one question quickly: does anything accept a TCP connection at this host and port?
/// libsmb2 reports several different failures with the same code, so this is how "the server is away"
/// is told apart from "the server said no".
public enum NetProbe {
    public static func canConnect(host: String, port: Int, timeout: TimeInterval = 2) -> Bool {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        #if canImport(Glibc)
        hints.ai_socktype = Int32(SOCK_STREAM.rawValue)
        #else
        hints.ai_socktype = SOCK_STREAM
        #endif
        var list: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &list) == 0, let first = list else { return false }
        defer { freeaddrinfo(list) }
        var node: UnsafeMutablePointer<addrinfo>? = first
        while let info = node {
            defer { node = info.pointee.ai_next }
            let fd = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
            if fd < 0 { continue }
            defer { close(fd) }
            let flags = fcntl(fd, F_GETFL, 0)
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            let result = connect(fd, info.pointee.ai_addr, info.pointee.ai_addrlen)
            if result == 0 { return true }
            if errno != EINPROGRESS { continue }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            if poll(&pfd, 1, Int32(timeout * 1000)) > 0 {
                var err: Int32 = 0
                var len = socklen_t(MemoryLayout<Int32>.size)
                if getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len) == 0, err == 0 { return true }
            }
        }
        return false
    }
}

/// Runs `operation`, but gives up after `seconds`. The abandoned work is cancelled and its result dropped.
/// Needed because a request on a connection that has silently died may never call back.
func withDeadline<T: Sendable>(_ seconds: TimeInterval, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    let gate = OnceGate()
    let holder = TaskHolder()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            let work = Task {
                do {
                    let value = try await operation()
                    if gate.claim() { continuation.resume(returning: value) }
                } catch {
                    if gate.claim() { continuation.resume(throwing: error) }
                }
                holder.finish()
            }
            let timer = Task {
                try? await Task.sleep(nanoseconds: UInt64(max(0.05, seconds) * 1_000_000_000))
                if gate.claim() {
                    work.cancel()
                    continuation.resume(throwing: ShareError.timedOut)
                }
            }
            holder.set(cancel: {
                if gate.claim() {
                    work.cancel()
                    timer.cancel()
                    continuation.resume(throwing: ShareError.cancelled)
                }
            }, finish: { timer.cancel() })
        }
    } onCancel: {
        holder.cancel()
    }
}

final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    func claim() -> Bool { lock.withLock { if claimed { return false }; claimed = true; return true } }
}

private final class TaskHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var onCancel: (() -> Void)?
    private var onFinish: (() -> Void)?
    private var cancelled = false
    private var finished = false
    func set(cancel: @escaping () -> Void, finish: @escaping () -> Void) {
        let (fireCancel, fireFinish): (Bool, Bool) = lock.withLock { onCancel = cancel; onFinish = finish; return (cancelled, finished) }
        if fireCancel { cancel() }
        if fireFinish { finish() }
    }
    /// The work ended by itself: stop the timer.
    func finish() {
        let action: (() -> Void)? = lock.withLock { finished = true; return onFinish }
        action?()
    }
    func cancel() {
        let action: (() -> Void)? = lock.withLock { cancelled = true; return onCancel }
        action?()
    }
}
