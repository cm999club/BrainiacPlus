// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import Foundation
import Observation
import UIKit

/// Il collegamento col computer: appaiamento, trasmissione, eventi di
/// ritorno, riconnessione.
///
/// Volutamente stupido come il telefono Android: cattura e inoltra. Voce,
/// parola d'ordine, trascrizione e risposta stanno sul computer, dove c'è
/// la GPU.
@MainActor
@Observable
final class LinkClient {
    enum Phase: Equatable {
        case idle
        /// Presenta l'invito del QR: «a 192.168.1.20:9465», «al punto
        /// d'incontro» (`HostPort.towardPhrase`).
        case pairing(String)
        /// Apre la trasmissione, verso dove come sopra.
        case connecting(String)
        case streaming
        /// Aspetta questi secondi prima di riprovare.
        case waitingToRetry(Int)
    }

    let store: LinkStore

    private(set) var phase: Phase = .idle
    /// Il motivo dell'ultimo problema, da mostrare così com'è (i rifiuti
    /// del computer sono già scritti per una persona).
    private(set) var message: String? = nil
    /// Lo stato dell'orecchio del computer (`listening`, `answering`…).
    private(set) var coreState: String? = nil
    private(set) var conversation = ConversationLog()
    /// Leggere ad alta voce le risposte.
    var speakReplies = true

    @ObservationIgnored private let mic = MicCapture()
    @ObservationIgnored private let speaker = Speaker()
    @ObservationIgnored private var activeConnection: LinkConnection?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var backoff = ReconnectBackoff()
    @ObservationIgnored private var mutedUntil: Date?
    @ObservationIgnored private var speechSeq = 0

    /// Quanto aspetta un indirizzo muto prima di passare al prossimo.
    nonisolated static let connectTimeout: TimeInterval = 10

    init(store: LinkStore) {
        self.store = store
    }

    // MARK: - Azioni

    /// Un link arrivato da fuori (Fotocamera di sistema, pagina web), in
    /// attesa di un «Collega» esplicito. Un link da una pagina web non deve
    /// poter far trasmettere la stanza a un computer qualsiasi.
    var pendingLink: PairingLink?

    /// Il link arrivato da fuori dall'app: niente parte da solo.
    func offer(rawLink: String) {
        guard let link = PairingLink.parse(rawLink) else {
            message = LinkCopy.notALink
            return
        }
        guard !link.isLegacy else {
            message = LinkCopy.legacyLink
            return
        }
        // Senza impronta non c'è niente da confermare: non si potrebbe
        // verificare il computer.
        guard link.fingerprint != nil else {
            message = LinkCopy.noFingerprint
            return
        }
        pendingLink = link
    }

    func acceptPending() {
        guard let link = pendingLink else { return }
        pendingLink = nil
        follow(link)
    }

    func dismissPending() {
        pendingLink = nil
    }

    /// Un link letto dallo scanner dentro l'app: inquadrare il QR è già
    /// l'intento di collegarsi.
    func handle(rawLink: String) {
        guard let link = PairingLink.parse(rawLink) else {
            message = LinkCopy.notALink
            return
        }
        // L'iPhone non ha mai parlato la v1: un QR v1 viene da un computer
        // vecchio, e seguirlo sostituirebbe il token col codice di quel QR.
        guard !link.isLegacy else {
            message = LinkCopy.legacyLink
            return
        }
        guard link.fingerprint != nil else {
            message = LinkCopy.noFingerprint
            return
        }
        follow(link)
    }

    private func follow(_ link: PairingLink) {
        // Mentre trasmette, un link nuovo non deve cambiare computer sotto
        // la trasmissione: prima «Ferma».
        guard phase != .streaming else {
            message = LinkCopy.busyStreaming
            return
        }
        pair(with: link)
    }

    /// Inquadrare il QR è già l'intento di parlare: appaiamento e poi
    /// trasmissione, in un tocco.
    func pair(with link: PairingLink) {
        stop()
        message = nil
        guard !link.isLegacy else {
            message = LinkCopy.legacyLink
            return
        }
        // Un QR del computer di oggi porta sempre l'impronta: senza, è un
        // computer vecchio, e l'invito non parte verso chi non si verifica.
        guard link.fingerprint != nil else {
            message = LinkCopy.noFingerprint
            return
        }
        runTask = Task { await self.runPair(link) }
    }

    /// «Scrivilo a mano»: indirizzo e invito, nessuna impronta da
    /// confrontare. Fiducia al primo uso, come Android: si accetta il
    /// certificato che risponde e, dopo `paired`, la sua impronta diventa
    /// quella salvata — da lì ogni trasmissione la pretende. Il QR resta la
    /// strada più sicura perché l'impronta la porta lui.
    func pairByHand(_ address: HostPort, invite: String) {
        stop()
        message = nil
        let link = PairingLink(host: address.host, port: address.port, invite: invite, code: nil)
        runTask = Task { await self.runPair(link) }
    }

    /// «Parla».
    func talk() {
        guard store.saved?.canStream == true else {
            message = LinkCopy.notLinked
            return
        }
        stop()
        message = nil
        backoff.reset()
        runTask = Task { await self.runStreamLoop() }
    }

    /// «Ferma» / «Annulla»: la persona l'ha scelto, quindi nessun motivo
    /// da mostrare e nessun tentativo automatico.
    func stop() {
        runTask?.cancel()
        runTask = nil
        activeConnection?.close(with: .normalClosure)
        activeConnection = nil
        mic.stop()
        speaker.stop()
        mutedUntil = nil
        setPhase(.idle)
    }

    /// Mostra un motivo nella riga dei problemi (per esempio un indirizzo
    /// scritto male a mano).
    func explain(_ text: String) {
        message = text
    }

    /// «Scollega questo iPhone».
    func forget() {
        stop()
        store.forgetAll()
        conversation.clear()
        coreState = nil
        message = nil
    }

    // MARK: - Appaiamento

    private func runPair(_ link: PairingLink) async {
        // `pin` è nil solo per l'appaiamento a mano (`pairByHand`): i link
        // senza impronta da QR e deep link si fermano prima.
        let pin = link.fingerprint
        guard let invite = link.invite,
              let hello = try? LinkEncoding.encode(PairRequest(
                  invite: invite,
                  device: store.deviceName,
                  deviceId: store.saved?.deviceId
              ))
        else { return }

        // Un indirizzo che risponde col certificato sbagliato non ferma gli
        // altri (un IP di casa può essere passato a un altro apparecchio),
        // ma se nessuno va bene il motivo da dire è quello, non «non
        // raggiungibile».
        // Il punto d'incontro del QR, per l'ultimo tentativo: a casa non
        // serve, fuori casa è l'unica strada.
        if pin != nil { PhoneRelay.shared.endpoint = link.relay }

        var sawWrongComputer = false
        for address in link.candidates {
            guard !Task.isCancelled else { return }
            setPhase(.pairing(address.towardPhrase))
            guard let target = await PhoneRelay.shared.resolve(address),
                  let connection = open(target, pin: pin)
            else { continue }

            let text: String
            do {
                text = try await Self.handshake(connection.socket, hello)
            } catch {
                if connection.pinMismatch { sawWrongComputer = true }
                close(connection)
                continue // muto, irraggiungibile o non è lui: il prossimo indirizzo
            }
            // Il certificato che ha appena risposto (verificato, o accettato
            // al primo uso).
            let seen = connection.seenFingerprint
            // Dopo `paired` il computer chiude comunque (1000): la
            // trasmissione si apre su un socket nuovo.
            close(connection)
            guard !Task.isCancelled else { return }

            switch HandshakeReply.decode(text) {
            case .paired(let paired)?:
                var saved = SavedLink(link: link, previous: store.saved)
                saved.apply(paired, seenFingerprint: seen)
                saved.prefer(address)
                store.save(saved)
                // Senza un'impronta il token non parte mai (`canStream` è
                // falso): meglio dirlo che tentare.
                guard saved.hasFingerprint else {
                    finish(LinkCopy.unexpectedReply)
                    return
                }
                backoff.reset()
                await runStreamLoop()
                return
            case .refused(let refused)?:
                // Il computer ha risposto: provare gli altri indirizzi
                // sostituirebbe il suo motivo vero con «non raggiungibile».
                if refused.afterwards == .forgetCredentials {
                    store.forgetCredentials()
                }
                finish(refused.reason)
                return
            case .accepted?, nil:
                finish(LinkCopy.unexpectedReply)
                return
            }
        }
        guard !Task.isCancelled,
              let reason = unreachableReason(in: link.candidates, relayRefusal: PhoneRelay.shared.bridge?.lastRefusal)
        else { return }
        finish(sawWrongComputer ? LinkCopy.wrongComputer : reason)
    }

    // MARK: - Trasmissione

    private enum StreamEnd: Sendable {
        case stopped
        case lost
        case micLost
        case micDenied
        case micFailed(String)
        case refused(Refused)
        /// Nessun indirizzo ha portato al computer: il motivo per la persona.
        case unreachable(String)
        /// Ha risposto un certificato diverso da quello salvato: riprovare
        /// non serve, serve un QR.
        case wrongComputer
    }

    private func runStreamLoop() async {
        while !Task.isCancelled {
            let end = await connectAndStream()
            guard !Task.isCancelled else { return }

            let reason: String
            switch end {
            case .stopped:
                return
            case .lost:
                reason = LinkCopy.lostLink
            case .unreachable(let why):
                reason = why
            case .wrongComputer:
                finish(LinkCopy.wrongComputer)
                return
            case .micLost:
                finish(LinkCopy.micLost)
                return
            case .micDenied:
                finish(LinkCopy.micDenied)
                return
            case .micFailed(let detail):
                finish(detail)
                return
            case .refused(let refused):
                switch refused.afterwards {
                case .forgetCredentials:
                    store.forgetCredentials()
                    finish(refused.reason)
                    return
                case .stop:
                    finish(refused.reason)
                    return
                case .retryLater:
                    reason = refused.reason
                }
            }

            guard let delay = backoff.next() else {
                finish("\(reason) \(LinkCopy.gaveUp)")
                return
            }
            message = reason
            setPhase(.waitingToRetry(Int(delay)))
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    private func connectAndStream() async -> StreamEnd {
        // Il token parte solo insieme all'impronta con cui verificare chi lo
        // riceve (`streamHandshake` è nil senza impronta).
        guard let saved = store.saved,
              let fingerprint = saved.fingerprint,
              let hello = try? saved.streamHandshake(deviceName: store.deviceName)
        else {
            return .refused(Refused(name: Refusal.notPaired.rawValue, reason: LinkCopy.notLinked))
        }

        var sawWrongComputer = false
        for address in saved.addresses {
            guard !Task.isCancelled else { return .stopped }
            setPhase(.connecting(address.towardPhrase))
            // Sempre l'impronta salvata: mai fiducia al primo uso col token.
            guard let target = await PhoneRelay.shared.resolve(address),
                  let connection = open(target, pin: fingerprint)
            else { continue }

            let text: String
            do {
                text = try await Self.handshake(connection.socket, hello)
            } catch {
                if connection.pinMismatch { sawWrongComputer = true }
                close(connection)
                if Task.isCancelled { return .stopped }
                continue
            }

            switch HandshakeReply.decode(text) {
            case .accepted?:
                store.prefer(address)
                return await stream(on: connection)
            case .refused(let refused)?:
                close(connection)
                return .refused(refused)
            case .paired?, nil:
                close(connection)
                return .refused(Refused(name: Refusal.malformed.rawValue, reason: LinkCopy.unexpectedReply))
            }
        }
        // Il primo provato è quello che ha funzionato l'ultima volta, magari
        // la tailnet: se nessuno risponde si nomina il primo di casa.
        let reason = unreachableReason(in: saved.addresses, relayRefusal: PhoneRelay.shared.bridge?.lastRefusal)
            ?? LinkCopy.unreachable(saved.addresses[0])
        return sawWrongComputer ? .wrongComputer : .unreachable(reason)
    }

    /// Il computer ha detto sì: si apre il microfono (solo ora: chiedere il
    /// permesso e poi essere rifiutati sarebbe un dialogo per niente).
    private func stream(on connection: LinkConnection) async -> StreamEnd {
        guard await MicCapture.requestPermission() else {
            close(connection)
            return .micDenied
        }
        guard !Task.isCancelled else {
            close(connection)
            return .stopped
        }

        let chunks: AsyncStream<Data>
        do {
            chunks = try mic.start()
        } catch {
            close(connection)
            return .micFailed(error.localizedDescription)
        }

        let socket = connection.socket
        backoff.reset()
        message = nil
        setPhase(.streaming)

        let end = await withTaskGroup(of: StreamEnd.self) { group in
            group.addTask { await self.sendLoop(socket, chunks) }
            group.addTask { await self.receiveLoop(socket) }
            group.addTask { await Self.pingLoop(socket) }
            let first = await group.next() ?? .lost
            // Il primo che finisce chiude tutto: socket giù, microfono giù.
            socket.cancel(with: .goingAway, reason: nil)
            group.cancelAll()
            return first
        }
        close(connection, with: .goingAway)
        if Task.isCancelled { return .stopped }
        mic.stop()
        coreState = nil
        return end
    }

    private func sendLoop(_ socket: URLSessionWebSocketTask, _ chunks: AsyncStream<Data>) async -> StreamEnd {
        for await chunk in chunks {
            // Mentre l'iPhone legge la risposta, il suo microfono sentirebbe
            // la sua stessa voce e il computer risponderebbe a sé stesso.
            if let until = mutedUntil, Date() < until { continue }
            do {
                try await Self.send(chunk, on: socket)
            } catch {
                return Task.isCancelled ? .stopped : .lost
            }
        }
        // Lo stream del microfono finisce da solo solo se il sistema l'ha
        // interrotto (una chiamata).
        return Task.isCancelled ? .stopped : .micLost
    }

    private func receiveLoop(_ socket: URLSessionWebSocketTask) async -> StreamEnd {
        while true {
            let text: String?
            do {
                text = try await Self.receiveText(socket)
            } catch {
                return Task.isCancelled ? .stopped : .lost
            }
            // Un evento sconosciuto o malformato non chiude l'audio.
            if let text, let event = LinkEvent.decode(text) {
                handle(event)
            }
        }
    }

    private func handle(_ event: LinkEvent) {
        switch event {
        case .state(let value):
            coreState = value
        case .heard(let text):
            conversation.heard(text)
        case .reply(let text):
            conversation.reply(text)
            guard speakReplies, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            // Sordo per la durata stimata (tetto di sicurezza), riaperto
            // quando la sintesi finisce più la coda d'eco. Conta solo
            // l'ultima frase: quella interrotta non riapre il microfono.
            speechSeq += 1
            let seq = speechSeq
            mutedUntil = Date().addingTimeInterval(SpeechTiming.estimate(text))
            speaker.speak(text) { [weak self] in
                guard let self, seq == self.speechSeq, self.mutedUntil != nil else { return }
                self.mutedUntil = Date().addingTimeInterval(SpeechTiming.echoTail)
            }
        }
    }

    // MARK: - Aiuti

    private func setPhase(_ next: Phase) {
        phase = next
        // Schermo sempre acceso durante la trasmissione (e mentre si
        // ricollega): un iPhone che si blocca smette di sentire.
        switch next {
        case .streaming, .connecting, .waitingToRetry:
            UIApplication.shared.isIdleTimerDisabled = true
        case .idle, .pairing:
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    /// Si ferma e dice perché.
    private func finish(_ reason: String) {
        message = reason
        mic.stop()
        coreState = nil
        setPhase(.idle)
    }

    /// Apre `wss://` verso l'indirizzo con una sessione sua, il cui
    /// delegate accetta solo il certificato con l'impronta `pin` (nil: solo
    /// l'appaiamento a mano, fiducia al primo uso). Una sessione per
    /// connessione: il delegate e ciò che ha visto non si mescolano fra un
    /// tentativo e l'altro.
    private func open(_ address: HostPort, pin: String?) -> LinkConnection? {
        guard let url = address.webSocketURL, url.scheme == "wss" else { return nil }
        let connection = LinkConnection(url: url, pin: pin)
        activeConnection = connection
        connection.socket.resume()
        return connection
    }

    private func close(_ connection: LinkConnection, with code: URLSessionWebSocketTask.CloseCode = .normalClosure) {
        connection.close(with: code)
        if activeConnection === connection { activeConnection = nil }
    }

    private enum LinkError: Error, Sendable {
        case timeout
        case unreadable
    }

    /// Manda il primo frame e aspetta la risposta, al più `connectTimeout`
    /// secondi. Allo scadere chiude il socket: è l'unico modo per sbloccare
    /// un `receive()` appeso (non risponde alla cancellazione dei Task).
    nonisolated private static func handshake(_ socket: URLSessionWebSocketTask, _ text: String) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                try await socket.send(.string(text))
                guard let reply = try await receiveText(socket) else { throw LinkError.unreadable }
                return reply
            }
            group.addTask {
                try await Task.sleep(for: .seconds(connectTimeout))
                socket.cancel(with: .goingAway, reason: nil)
                throw LinkError.timeout
            }
            defer { group.cancelAll() }
            guard let reply = try await group.next() else { throw LinkError.timeout }
            return reply
        }
    }

    nonisolated private static func receiveText(_ socket: URLSessionWebSocketTask) async throws -> String? {
        switch try await socket.receive() {
        case .string(let text):
            return text
        case .data:
            return nil // il computer non manda binari: si ignorano
        @unknown default:
            return nil
        }
    }

    nonisolated private static func send(_ data: Data, on socket: URLSessionWebSocketTask) async throws {
        try await socket.send(.data(data))
    }

    /// Anche l'iPhone deve accorgersi di un computer sparito senza chiudere
    /// (riavvio, rete cambiata): un ping ogni 5 s, 10 s per la risposta.
    nonisolated private static func pingLoop(_ socket: URLSessionWebSocketTask) async -> StreamEnd {
        while true {
            do {
                try await Task.sleep(for: .seconds(5))
            } catch {
                return .stopped
            }
            guard await ping(socket) else {
                return Task.isCancelled ? .stopped : .lost
            }
        }
    }

    nonisolated private static func ping(_ socket: URLSessionWebSocketTask) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let once = OnceFlag()
            socket.sendPing { error in
                if once.claim() { continuation.resume(returning: error == nil) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
                if once.claim() { continuation.resume(returning: false) }
            }
        }
    }
}

/// Un socket con la sua sessione e il suo delegate di pinning. URLSession
/// tiene il delegate finché non la si invalida: `close` lo fa sempre,
/// altrimenti ogni tentativo lascerebbe una sessione viva.
@MainActor
private final class LinkConnection {
    let socket: URLSessionWebSocketTask
    private let session: URLSession
    private let pinning: PinningDelegate

    init(url: URL, pin: String?) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        // Niente cache né cookie: è un canale, non una navigazione.
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        pinning = PinningDelegate(expected: pin)
        session = URLSession(configuration: configuration, delegate: pinning, delegateQueue: nil)
        socket = session.webSocketTask(with: url)
    }

    /// Vero se il computer ha presentato un certificato diverso
    /// dall'impronta attesa.
    var pinMismatch: Bool { pinning.state.isMismatch }

    /// L'impronta del certificato accettato su questa connessione.
    var seenFingerprint: String? { pinning.state.seenFingerprint }

    func close(with code: URLSessionWebSocketTask.CloseCode) {
        socket.cancel(with: code, reason: nil)
        session.invalidateAndCancel()
    }
}

/// Vero una volta sola: la continuation del ping si riprende o dal pong o
/// dallo scadere, mai da entrambi.
private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.withLock {
            guard !claimed else { return false }
            claimed = true
            return true
        }
    }
}
#endif
