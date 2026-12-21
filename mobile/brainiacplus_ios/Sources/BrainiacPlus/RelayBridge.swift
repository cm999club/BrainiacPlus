// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import Foundation
import Network

/// Il ponte verso il punto d'incontro, come `RelayPhoneBridge` su Android:
/// una porta su `127.0.0.1` che il client di sempre prova per ultima. Ogni
/// connessione locale diventa un flusso (`…/connect`) verso la stanza del
/// computer sul relay, e il ponte copia byte nei due sensi.
///
/// Il client ci parla in TLS con l'impronta del QR come a ogni altro
/// indirizzo (`PinningDelegate` guarda il certificato, non il nome): il
/// ponte e il relay vedono solo byte cifrati.
///
/// Il WebSocket verso il relay invece è un sito qualunque: certificati del
/// sistema, nessun pinning.
final class RelayBridge: @unchecked Sendable {
    let endpoint: RelayEndpoint

    private let queue = DispatchQueue(label: "com.cm999club.brainiacplus.relay")
    private let lock = NSLock()
    private var listener: NWListener?
    private var readyPort: UInt16?
    private var waiters: [CheckedContinuation<UInt16?, Never>] = []
    private var lastStatusCode: Int?
    private let session: URLSession

    init(endpoint: RelayEndpoint) {
        self.endpoint = endpoint
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        session = URLSession(configuration: configuration)
    }

    deinit {
        listener?.cancel()
        session.invalidateAndCancel()
    }

    /// Lo stato HTTP con cui il relay ha rifiutato l'ultimo flusso (503:
    /// computer non collegato), nil dopo un flusso aperto.
    var lastRefusal: Int? {
        lock.withLock { lastStatusCode }
    }

    /// La porta locale, aperta la prima volta che serve. Nil se il sistema
    /// non la apre.
    func localPort() async -> UInt16? {
        if let port = lock.withLock({ readyPort }) { return port }
        return await withCheckedContinuation { continuation in
            let startNow: Bool = lock.withLock {
                waiters.append(continuation)
                return listener == nil
            }
            if startNow { startListener() }
        }
    }

    func stop() {
        let old: NWListener? = lock.withLock {
            let current = listener
            listener = nil
            readyPort = nil
            return current
        }
        old?.cancel()
        resumeWaiters(with: nil)
    }

    // MARK: - Ascolto

    private func startListener() {
        let parameters = NWParameters.tcp
        // Solo il loopback: nessun altro sulla Wi-Fi entra nel ponte.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        parameters.allowLocalEndpointReuse = true
        let created: NWListener
        do {
            created = try NWListener(using: parameters)
        } catch {
            resumeWaiters(with: nil)
            return
        }
        lock.withLock { listener = created }
        created.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        created.stateUpdateHandler = { [weak self, weak created] state in
            guard let self else { return }
            switch state {
            case .ready:
                let port = created?.port?.rawValue
                self.lock.withLock { self.readyPort = port }
                self.resumeWaiters(with: port)
            case .failed, .cancelled:
                self.lock.withLock {
                    if self.listener === created {
                        self.listener = nil
                        self.readyPort = nil
                    }
                }
                self.resumeWaiters(with: nil)
            default:
                break
            }
        }
        created.start(queue: queue)
    }

    private func resumeWaiters(with port: UInt16?) {
        let pending: [CheckedContinuation<UInt16?, Never>] = lock.withLock {
            let all = waiters
            waiters = []
            return all
        }
        for waiter in pending { waiter.resume(returning: port) }
    }

    // MARK: - Un flusso

    private func accept(_ local: NWConnection) {
        guard let url = endpoint.connectURL else {
            local.cancel()
            return
        }
        let remote = session.webSocketTask(with: url)
        let pipe = RelayPipe(local: local, remote: remote) { [weak self] statusCode in
            guard let self else { return }
            self.lock.withLock { self.lastStatusCode = statusCode }
        }
        local.start(queue: queue)
        remote.resume()
        pipe.run()
    }
}

/// Copia byte fra la connessione locale e il WebSocket del relay finché uno
/// dei due si chiude, poi chiude l'altro. Solo frame binari: un testo dal
/// relay su un flusso non ha significato e lo chiude (come Android).
private final class RelayPipe: @unchecked Sendable {
    private let local: NWConnection
    private let remote: URLSessionWebSocketTask
    private let report: @Sendable (Int?) -> Void
    private let lock = NSLock()
    private var closed = false
    private var opened = false

    init(local: NWConnection, remote: URLSessionWebSocketTask, report: @escaping @Sendable (Int?) -> Void) {
        self.local = local
        self.remote = remote
        self.report = report
    }

    func run() {
        readLocal()
        readRemote()
    }

    private func readLocal() {
        local.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [self] data, _, isComplete, error in
            if let data, !data.isEmpty {
                remote.send(.data(data)) { [self] sendError in
                    if sendError != nil { finish() }
                }
            }
            if isComplete || error != nil {
                finish()
                return
            }
            readLocal()
        }
    }

    private func readRemote() {
        remote.receive { [self] result in
            switch result {
            case .success(.data(let data)):
                markOpened()
                local.send(content: data, completion: .contentProcessed { [self] error in
                    if error != nil { finish() }
                })
                readRemote()
            case .success:
                finish()
            case .failure:
                // Il relay ha risposto con uno stato invece del WebSocket:
                // URLSession lo lascia in `response`.
                let status = (remote.response as? HTTPURLResponse)?.statusCode
                if !hasOpened, let status, status != 101 { report(status) }
                finish()
            }
        }
    }

    private var hasOpened: Bool { lock.withLock { opened } }

    private func markOpened() {
        let first: Bool = lock.withLock {
            defer { opened = true }
            return !opened
        }
        if first { report(nil) }
    }

    private func finish() {
        let already: Bool = lock.withLock {
            defer { closed = true }
            return closed
        }
        guard !already else { return }
        remote.cancel(with: .goingAway, reason: nil)
        local.cancel()
    }
}

/// Il ponte di adesso, uno solo per app: l'iPhone ha un computer solo.
/// Cambiare punto d'incontro chiude il ponte di prima.
@MainActor
final class PhoneRelay {
    static let shared = PhoneRelay()

    private(set) var bridge: RelayBridge?

    var endpoint: RelayEndpoint? {
        didSet {
            guard endpoint != oldValue else { return }
            bridge?.stop()
            bridge = endpoint.map(RelayBridge.init(endpoint:))
        }
    }

    /// Dove collegarsi davvero: il segnaposto del punto d'incontro diventa il
    /// ponte locale; la strada diretta l'iPhone non la fa (nil, si passa
    /// oltre); ogni altro indirizzo resta com'è. Un nome `.local` lo risolve
    /// iOS da sé con Bonjour.
    func resolve(_ address: HostPort) async -> HostPort? {
        if address == directMarker { return nil }
        guard address == relayMarker else { return address }
        guard let bridge, let port = await bridge.localPort() else { return nil }
        return HostPort(host: "127.0.0.1", port: Int(port))
    }

    /// Perché il punto d'incontro non ha portato al computer, per la persona.
    var refusalReason: String? {
        bridge?.lastRefusal.flatMap(RelayStatus.reason(for:))
    }
}
#endif
