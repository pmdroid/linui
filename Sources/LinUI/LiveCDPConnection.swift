#if os(macOS)
    import Foundation

    @MainActor
    final class LiveCDPConnection {
        enum Failure: String, Error {
            case noEndpoint = "no-cdp-endpoint"
            case wrongProcess = "cdp-process-mismatch"
            case ambiguousWindow = "cdp-window-unverified"
            case ambiguousPage = "cdp-page-unverified"
            case viewportUnavailable = "cdp-viewport-unverified"
            case outsideViewport = "point-outside-viewport"
            case unsupportedPointer = "cdp-unsupported-pointer"
            case interactionEnded = "cdp-interaction-ended"
            case invalidResponse = "cdp-invalid-response"
            case rejected = "cdp-command-rejected"
        }

        private struct Version: Decodable {
            let webSocketDebuggerUrl: URL
        }

        private let socket: URLSessionWebSocketTask
        private let session: URLSession
        private var nextID = 0

        private init(endpoint: URL, session: URLSession) {
            self.session = session
            socket = session.webSocketTask(with: endpoint)
            socket.maximumMessageSize = 1_048_576
            socket.resume()
        }

        static func connect(port: Int) async throws -> LiveCDPConnection {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 0.75
            config.timeoutIntervalForResource = 2
            let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
            do {
                guard let url = URL(string: "http://127.0.0.1:\(port)/json/version") else {
                    throw Failure.noEndpoint
                }
                let (data, response) = try await session.data(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      let endpoint = try? JSONDecoder().decode(Version.self, from: data).webSocketDebuggerUrl,
                      endpoint.scheme == "ws", endpoint.host == "127.0.0.1", endpoint.port == port,
                      endpoint.path.hasPrefix("/devtools/browser/"),
                      endpoint.user == nil, endpoint.password == nil, endpoint.query == nil
                else {
                    throw Failure.noEndpoint
                }
                return LiveCDPConnection(endpoint: endpoint, session: session)
            } catch {
                session.invalidateAndCancel()
                throw Failure.noEndpoint
            }
        }

        func close() {
            session.invalidateAndCancel()
        }

        func command(
            _ method: String,
            params: [String: Any] = [:],
            pageSession: String? = nil
        ) async throws -> [String: Any] {
            nextID += 1
            let id = nextID
            var request: [String: Any] = ["id": id, "method": method, "params": params]
            request["sessionId"] = pageSession
            let data = try JSONSerialization.data(withJSONObject: request)
            guard let body = String(bytes: data, encoding: .utf8) else { throw Failure.invalidResponse }
            let timeout = Task {
                try await Task.sleep(for: .milliseconds(750))
                close()
            }
            defer { timeout.cancel() }
            try await socket.send(.string(body))
            while !Task.isCancelled {
                guard case let .string(body) = try await socket.receive(),
                      let reply = try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
                else {
                    throw Failure.invalidResponse
                }
                guard reply["id"] as? Int == id else { continue }
                if let result = reply["result"] as? [String: Any] {
                    return result
                }
                throw Failure.rejected
            }
            throw CancellationError()
        }

        private final class NoRedirect: NSObject, URLSessionTaskDelegate {
            func urlSession(
                _: URLSession,
                task _: URLSessionTask,
                willPerformHTTPRedirection _: HTTPURLResponse,
                newRequest _: URLRequest,
                completionHandler: @escaping @Sendable (URLRequest?) -> Void
            ) {
                completionHandler(nil)
            }
        }
    }
#endif
