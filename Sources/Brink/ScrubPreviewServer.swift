import Foundation
import Network

/// Tiny loopback-only (127.0.0.1:47621) Server-Sent Events server that notifies the
/// companion Verge browser extension during bottom-edge media scrubbing so YouTube
/// renders its real native frame-thumbnail preview card directly inside the player.
final class ScrubPreviewServer {
    static let shared = ScrubPreviewServer()
    static let port: UInt16 = 47621

    private let queue = DispatchQueue(label: "com.verge.scrub-server", qos: .utility)
    private var listener: NWListener?
    private var clients: [NWConnection] = []

    private init() {}

    func start() {
        queue.async { [weak self] in
            guard let self = self, self.listener == nil else { return }
            let params = NWParameters.tcp
            params.requiredLocalEndpoint = NWEndpoint.hostPort(
                host: NWEndpoint.Host("127.0.0.1"),
                port: NWEndpoint.Port(rawValue: Self.port)!
            )
            do {
                let listener = try NWListener(using: params)
                listener.newConnectionHandler = { [weak self] conn in
                    self?.handleConnection(conn)
                }
                listener.stateUpdateHandler = { [weak self] state in
                    if case .failed = state {
                        self?.listener?.cancel()
                        self?.listener = nil
                    }
                }
                listener.start(queue: self.queue)
                self.listener = listener
            } catch {
                self.listener = nil
            }
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self = self else { return }
            for conn in self.clients {
                conn.cancel()
            }
            self.clients.removeAll()
            self.listener?.cancel()
            self.listener = nil
        }
    }

    func sendScrub(progress: Double, elapsed: Double, duration: Double) {
        let json = String(format: #"{"type":"scrub","progress":%.4f,"elapsed":%.2f,"duration":%.2f}"#, progress, elapsed, duration)
        broadcast(json)
    }

    func sendEnd() {
        broadcast(#"{"type":"end"}"#)
    }

    func sendCancel() {
        broadcast(#"{"type":"cancel"}"#)
    }

    private func handleConnection(_ conn: NWConnection) {
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.removeClient(conn)
            default:
                break
            }
        }
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 2048) { [weak self] data, _, _, error in
            guard let self = self, error == nil, let data = data,
                  let req = String(data: data, encoding: .utf8) else {
                conn.cancel()
                return
            }

            if req.hasPrefix("OPTIONS ") {
                let resp = "HTTP/1.1 204 No Content\r\nAccess-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: GET, OPTIONS\r\nAccess-Control-Allow-Headers: *\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                conn.send(content: resp.data(using: .utf8), completion: .contentProcessed { _ in conn.cancel() })
                return
            }

            if req.hasPrefix("GET /events") {
                let header = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: keep-alive\r\nAccess-Control-Allow-Origin: *\r\n\r\n: connected\n\n"
                self.clients.append(conn)
                conn.send(content: header.data(using: .utf8), completion: .contentProcessed { err in
                    if err != nil {
                        self.removeClient(conn)
                    }
                })
                return
            }

            let notFound = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            conn.send(content: notFound.data(using: .utf8), completion: .contentProcessed { _ in conn.cancel() })
        }
    }

    private func broadcast(_ json: String) {
        queue.async { [weak self] in
            guard let self = self, !self.clients.isEmpty else { return }
            guard let payload = "data: \(json)\n\n".data(using: .utf8) else { return }
            for conn in self.clients {
                conn.send(content: payload, completion: .contentProcessed { err in
                    if err != nil {
                        self.removeClient(conn)
                    }
                })
            }
        }
    }

    private func removeClient(_ conn: NWConnection) {
        clients.removeAll { $0 === conn }
        conn.cancel()
    }
}
