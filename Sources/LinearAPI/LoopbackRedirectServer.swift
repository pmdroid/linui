import Foundation
#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

public enum LoopbackServerError: Error, Equatable, Sendable {
    /// `bind` or `listen` failed, usually because another app has the port.
    case cannotListen(port: UInt16, errno: Int32)
}

/// Answers Linear's development redirect on `localhost` (see
/// `LoopbackRedirect`) for the length of one sign-in.
///
/// It binds the loopback addresses only (`127.0.0.1`, and `::1` when the
/// host has IPv6), so nothing outside this machine can reach it. Requests are
/// served one at a time on a background thread.
public final class LoopbackRedirectServer: @unchecked Sendable {
    public let endpoint: LoopbackEndpoint
    public let target: URL

    private let lock = NSLock()
    private var sockets: [Int32] = []
    private var wakePipe: [Int32] = []
    private var isRunning = false
    private var boundPort: UInt16 = 0
    /// Signalled when the serving thread has closed every socket.
    private var stopped: DispatchSemaphore?

    /// - Parameters:
    ///   - endpoint: port and path from the redirect URI. Port 0 picks a free
    ///     port, which tests use; read it back from `port`.
    ///   - target: where the callback is forwarded.
    public init(endpoint: LoopbackEndpoint, target: URL = LinearRedirect.appFallback) {
        self.endpoint = endpoint
        self.target = target
    }

    deinit {
        stop()
    }

    /// The port the server listens on, once started.
    public var port: UInt16 {
        lock.withLock { boundPort }
    }

    /// Binds the port and starts serving. Throws when the port is taken.
    public func start() throws {
        try lock.withLock {
            guard !isRunning else {
                return
            }
            let ipv4 = try Self.listeningSocket(family: AF_INET, port: endpoint.port)
            let port = Self.localPort(of: ipv4)
            var listening = [ipv4]
            // Browsers may resolve localhost to ::1 first. A host without IPv6
            // still works over 127.0.0.1.
            if let ipv6 = try? Self.listeningSocket(family: AF_INET6, port: port) {
                listening.append(ipv6)
            }
            var pipeEnds: [Int32] = [0, 0]
            guard pipe(&pipeEnds) == 0 else {
                listening.forEach { _ = closeDescriptor($0) }
                throw LoopbackServerError.cannotListen(port: port, errno: errno)
            }
            sockets = listening
            wakePipe = pipeEnds
            boundPort = port
            isRunning = true
            let stopped = DispatchSemaphore(value: 0)
            self.stopped = stopped
            let thread = Thread { [self, listening, wake = pipeEnds[0]] in
                serve(listening: listening, wake: wake)
                stopped.signal()
            }
            thread.name = "LinUI OAuth loopback"
            thread.start()
        }
    }

    /// Stops accepting connections and frees the port before returning, so
    /// the next sign-in can bind it again. Safe to call twice.
    public func stop() {
        let stopped: DispatchSemaphore? = lock.withLock {
            guard isRunning else {
                return nil
            }
            isRunning = false
            var byte: UInt8 = 1
            _ = write(wakePipe[1], &byte, 1)
            defer { self.stopped = nil }
            return self.stopped
        }
        // Immediate unless a request is being served, which times out in 2 s.
        _ = stopped?.wait(timeout: .now() + 3)
    }

    // MARK: - Serving

    private func serve(listening: [Int32], wake: Int32) {
        var descriptors = (listening + [wake]).map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
        while lock.withLock({ isRunning }) {
            let ready = poll(&descriptors, nfds_t(descriptors.count), 1000)
            guard ready > 0 else {
                continue
            }
            for index in listening.indices where descriptors[index].revents & Int16(POLLIN) != 0 {
                let client = accept(listening[index], nil, nil)
                if client >= 0 {
                    handle(client)
                }
            }
        }
        lock.withLock {
            (sockets + wakePipe).forEach { _ = closeDescriptor($0) }
            sockets = []
            wakePipe = []
        }
    }

    private func handle(_ client: Int32) {
        defer { _ = closeDescriptor(client) }
        Self.configureClient(client)
        guard let head = Self.readHead(client) else {
            return
        }
        let response = LoopbackRedirect.response(forRequest: head, path: endpoint.path, forwardTo: target)
        response.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let sent = sendBytes(client, buffer.baseAddress! + offset, buffer.count - offset)
                guard sent > 0 else {
                    return
                }
                offset += sent
            }
        }
    }

    /// Reads until the blank line that ends the request head, up to 16 KB.
    private static func readHead(_ client: Int32) -> String? {
        var received = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let terminator = Data("\r\n\r\n".utf8)
        while received.count < 16384 {
            let count = read(client, &chunk, chunk.count)
            guard count > 0 else {
                break
            }
            received.append(contentsOf: chunk[0 ..< count])
            if received.range(of: terminator) != nil {
                break
            }
        }
        return String(bytes: received, encoding: .utf8).flatMap { $0.isEmpty ? nil : $0 }
    }

    // MARK: - Sockets

    private static func listeningSocket(family: Int32, port: UInt16) throws -> Int32 {
        let descriptor = socket(family, streamType, 0)
        guard descriptor >= 0 else {
            throw LoopbackServerError.cannotListen(port: port, errno: errno)
        }
        var enabled: Int32 = 1
        let optionSize = socklen_t(MemoryLayout<Int32>.size)
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &enabled, optionSize)
        if family == AF_INET6 {
            setsockopt(descriptor, Int32(IPPROTO_IPV6), IPV6_V6ONLY, &enabled, optionSize)
        }
        let bound = family == AF_INET ? bindIPv4(descriptor, port: port) : bindIPv6(descriptor, port: port)
        guard bound == 0, listen(descriptor, 8) == 0 else {
            let failure = errno
            _ = closeDescriptor(descriptor)
            throw LoopbackServerError.cannotListen(port: port, errno: failure)
        }
        return descriptor
    }

    private static func bindIPv4(_ descriptor: Int32, port: UInt16) -> Int32 {
        var address = sockaddr_in()
        #if canImport(Darwin)
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = UInt32(0x7F00_0001).bigEndian
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    private static func bindIPv6(_ descriptor: Int32, port: UInt16) -> Int32 {
        var address = sockaddr_in6()
        #if canImport(Darwin)
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        #endif
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_port = port.bigEndian
        address.sin6_addr = in6addr_loopback
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }
    }

    private static func localPort(of descriptor: Int32) -> UInt16 {
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &length)
            }
        }
        return UInt16(bigEndian: address.sin_port)
    }

    /// A slow or idle client can't hold the thread for more than 2 seconds,
    /// and a closed connection can't raise SIGPIPE.
    private static func configureClient(_ client: Int32) {
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        let size = socklen_t(MemoryLayout<timeval>.size)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, size)
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, size)
        #if canImport(Darwin)
            var enabled: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        #endif
    }

    #if canImport(Darwin)
        private static let streamType = SOCK_STREAM
    #else
        private static let streamType = Int32(SOCK_STREAM.rawValue)
    #endif
}

private func closeDescriptor(_ descriptor: Int32) -> Int32 {
    close(descriptor)
}

private func sendBytes(_ descriptor: Int32, _ bytes: UnsafeRawPointer, _ count: Int) -> Int {
    #if canImport(Darwin)
        send(descriptor, bytes, count, 0)
    #else
        send(descriptor, bytes, count, Int32(MSG_NOSIGNAL))
    #endif
}
