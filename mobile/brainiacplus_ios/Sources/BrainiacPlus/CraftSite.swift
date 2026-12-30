// NON VERIFICATO su un iPad vero: compila solo con l'SDK iOS.
#if canImport(UIKit)
import BrainiacLink
import Foundation
import Network

/// Il piccolo sito di un'app creativa: serve i file di una cartella su
/// `127.0.0.1` finché la pagina è aperta. È codice dell'app, non un altro
/// programma: iPadOS lo ferma quando l'app va in secondo piano.
///
/// La porta è fissa perché le preferenze della pagina sono legate al suo
/// indirizzo; se è occupata se ne prende un'altra, e quelle preferenze per
/// una volta non si vedono.
final class CraftSite: @unchecked Sendable {
    static let usualPort: UInt16 = 9470

    private let folder: URL
    private let moved: [String: String]
    private let queue = DispatchQueue(label: "com.cm999club.brainiacplus.craft")
    /// Toccato solo da [queue].
    private var listener: NWListener?

    init(folder: URL, moved: [String: String]) {
        self.folder = folder
        self.moved = moved
    }

    deinit { listener?.cancel() }

    /// Apre la porta e dice l'indirizzo della pagina.
    func open() async throws -> URL {
        let port: UInt16
        do {
            port = try await listen(on: NWEndpoint.Port(rawValue: Self.usualPort)!)
        } catch {
            port = try await listen(on: .any)
        }
        return URL(string: "http://127.0.0.1:\(port)/")!
    }

    func close() {
        queue.async { [self] in
            listener?.cancel()
            listener = nil
        }
    }

    private func listen(on port: NWEndpoint.Port) async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                let parameters = NWParameters.tcp
                // Solo il loopback: nessun altro sulla Wi-Fi entra qui.
                parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
                parameters.allowLocalEndpointReuse = true
                let created: NWListener
                do {
                    created = try NWListener(using: parameters)
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                listener?.cancel()
                listener = created
                created.newConnectionHandler = { [weak self, weak created] connection in
                    guard let self, let port = created?.port?.rawValue else { return connection.cancel() }
                    connection.start(queue: self.queue)
                    self.read(connection, LocalSite(port: port, moved: self.moved), Data())
                }
                // Gli stati arrivano tutti su [queue], uno per volta.
                nonisolated(unsafe) var waiting: CheckedContinuation<UInt16, any Error>? = continuation
                created.stateUpdateHandler = { [weak created] state in
                    switch state {
                    case .ready:
                        waiting?.resume(returning: created?.port?.rawValue ?? 0)
                        waiting = nil
                    case .failed(let error), .waiting(let error):
                        created?.cancel()
                        waiting?.resume(throwing: error)
                        waiting = nil
                    case .cancelled:
                        waiting?.resume(throwing: CancellationError())
                        waiting = nil
                    default:
                        break
                    }
                }
                created.start(queue: queue)
            }
        }
    }

    // MARK: - Una richiesta

    private func read(_ connection: NWConnection, _ site: LocalSite, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] chunk, _, done, error in
            guard let self else { return connection.cancel() }
            let request = before + (chunk ?? Data())
            if let end = request.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: request[request.startIndex..<end.lowerBound], as: UTF8.self)
                self.answer(connection, site.reply(to: head))
            } else if request.count > LocalSite.longestRequest {
                self.answer(connection, .status(413))
            } else if done || error != nil {
                connection.cancel()
            } else {
                self.read(connection, site, request)
            }
        }
    }

    private func answer(_ connection: NWConnection, _ reply: LocalSite.Reply) {
        switch reply {
        case .status(let status):
            send(connection, LocalSite.head(status: status))
        case .file(let path, let type, let bodyWanted):
            guard let body = try? Data(contentsOf: folder.appending(path: path), options: .mappedIfSafe) else {
                return send(connection, LocalSite.head(status: 404))
            }
            let head = LocalSite.head(status: 200, type: type, length: body.count)
            send(connection, bodyWanted ? head + body : head)
        }
    }

    private func send(_ connection: NWConnection, _ data: Data) {
        connection.send(
            content: data, contentContext: .finalMessage, isComplete: true,
            completion: .contentProcessed { _ in connection.cancel() })
    }
}
#endif
