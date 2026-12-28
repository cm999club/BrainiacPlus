// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import Foundation
import Observation

/// Perché una pagina non si è letta, con le parole per la persona.
struct ReadFailure: Error {
    let reason: String
}

/// Quello che una pagina legge dal computer: l'ultima lettura buona, e il
/// motivo finché non ce n'è una.
@MainActor
@Observable
final class Live<Value> {
    private(set) var value: Value?
    private(set) var failure: String?
    @ObservationIgnored private let read: @MainActor () async throws -> Value

    init(_ read: @escaping @MainActor () async throws -> Value) {
        self.read = read
    }

    func refresh() async {
        do {
            value = try await read()
            failure = nil
        } catch let error as ReadFailure {
            failure = error.reason
        } catch {
            failure = LinkCopy.lostLink
        }
    }

    /// Rilegge finché la pagina si vede.
    func follow(every pause: Duration = SessionClient.refreshEvery) async {
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: pause) } catch { return }
        }
    }

    /// Il computer ha risposto a un'azione con lo stato nuovo.
    func set(_ value: Value) { self.value = value }
}

/// La sessione dati col computer, per tutte le pagine: sullo stesso :9465 TLS
/// della voce, col token del dispositivo, ma senza audio. Richieste
/// `{id, method, params}`, risposte per id. Si apre quando l'app è davanti
/// alla persona, legge a intervalli e si chiude quando va dietro (nessun
/// socket acceso in background).
@MainActor
@Observable
final class SessionClient {
    enum State: Equatable {
        case idle
        case connecting(String)
        case open
        /// Il motivo per la persona; `retrying` se riprova da sola.
        case failed(String, retrying: Bool)
    }

    let store: LinkStore

    private(set) var state: State = .idle
    /// I loghi dei progetti già chiesti; nil = il computer non l'ha mandato.
    private(set) var logos: [String: PhoneLogoItem?] = [:]
    private(set) var status: PhoneStatusItem?
    private(set) var interactions: [PhoneInteractionItem] = []
    private(set) var projects: [PhoneProjectItem] = []
    /// Se questo iPhone può rispondere alle domande del Core: il permesso
    /// «Può far lavorare l'agente» del pannello del computer.
    private(set) var canAnswer = false
    /// Cosa può fare l'agente da qui (`agent.access`); nil finché non arriva,
    /// e da un computer di prima.
    private(set) var access: PhoneAgentAccess?
    /// La persona ha chiuso l'invito a chiedere il permesso: fino al
    /// prossimo avvio non torna.
    var accessInviteClosed = false
    /// La chat che il computer mostra adesso e se il Core sta lavorando.
    private(set) var focus: PhoneFocus?
    /// I motori e i modelli del computer; nil finché non arrivano.
    private(set) var models: PhoneModelsState?
    /// Perché i modelli non si leggono (un computer di una versione prima).
    private(set) var modelsFailure: String?
    /// Com'è finita l'ultima azione sui modelli, finché non la si chiude.
    private(set) var modelsOutcome: PhoneModelOutcome?
    /// Cosa sa creare il computer per questo telefono; nil finché non arriva,
    /// e da un computer di prima.
    private(set) var gallery: PhoneProjectGallery?
    /// Perché la galleria non c'è.
    private(set) var galleryFailure: String?
    /// L'ultimo no del computer a una richiesta della persona.
    var notice: String?

    @ObservationIgnored private var connection: LinkConnection?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var nextId = 1
    /// L'app è davanti alla persona.
    @ObservationIgnored private var isShown = false
    /// L'esito già visto: quello di un'azione di prima non si annuncia.
    @ObservationIgnored private var seenOutcome: Int?
    @ObservationIgnored private var pending: [Int: CheckedContinuation<LinkJSON, Error>] = [:]
    /// Chi ascolta gli eventi della chat: la chat aperta sullo schermo.
    @ObservationIgnored var chatListener: (@MainActor (ChatEvent) -> Void)?

    /// Ogni quanto si rileggono stato, domande e progetti.
    nonisolated static let refreshEvery: Duration = .seconds(5)
    nonisolated static let callTimeout: Duration = .seconds(15)
    /// Ogni quanto si chiede a che punto è un progetto che nasce.
    nonisolated static let creationEvery: Duration = .seconds(1)

    init(store: LinkStore) {
        self.store = store
    }

    /// Il no a una richiesta, già scritto per la persona.
    struct CallFailure: Error {
        let error: SessionError
    }

    /// C'è un computer da cui leggere: collegato con un QR, anche se adesso
    /// non risponde.
    var isLinked: Bool {
        #if DEBUG
        if demo != nil { return true }
        #endif
        return store.saved?.canStream == true
    }

    var isOpen: Bool { state == .open }

    // MARK: - Ciclo di vita

    /// L'app è davanti: si apre la sessione.
    func attach() {
        isShown = true
        start()
    }

    /// L'app è andata dietro. Un attimo di pazienza: chi passa a un'altra
    /// app e torna subito ritrova il collegamento com'era.
    func detach() {
        isShown = false
        Task {
            try? await Task.sleep(for: .seconds(1))
            if !self.isShown { self.stop() }
        }
    }

    /// «Riprova»: da capo, subito.
    func retry() {
        stop()
        start()
    }

    /// Il computer collegato è un altro, o non c'è più: quello che si vede
    /// non è più suo.
    func relink() {
        stop()
        status = nil
        interactions = []
        projects = []
        canAnswer = false
        access = nil
        accessInviteClosed = false
        focus = nil
        models = nil
        modelsFailure = nil
        modelsOutcome = nil
        seenOutcome = nil
        gallery = nil
        galleryFailure = nil
        logos = [:]
        if isShown { start() }
    }

    /// Apre la sessione, se non lo è già.
    private func start() {
        guard runTask == nil else { return }
        #if DEBUG
        if demo != nil {
            state = .open
            runTask = Task { await self.refreshLoop() }
            return
        }
        #endif
        guard store.saved?.canStream == true else {
            state = .failed(LinkCopy.notLinked, retrying: false)
            return
        }
        runTask = Task { await self.run() }
    }

    private func stop() {
        runTask?.cancel()
        runTask = nil
        drop()
        state = .idle
    }

    #if DEBUG
    /// Le risposte d'esempio, metodo per metodo (`tool/demo.json`): la CI ci
    /// fotografa le schermate nel Simulatore senza un computer. Non esiste
    /// nell'app pubblicata.
    @ObservationIgnored private var demo: LinkJSON?

    func showDemo(_ answers: LinkJSON) { demo = answers }
    #endif

    private func run() async {
        var backoff = ReconnectBackoff()
        while !Task.isCancelled {
            switch await connect() {
            case .open(let connection):
                backoff.reset()
                await serve(connection)
                drop()
                guard !Task.isCancelled else { return }
                state = .failed(LinkCopy.lostLink, retrying: true)
            case .unreachable(let reason):
                state = .failed(reason, retrying: true)
            case .refused(let refused):
                // Le credenziali le cura la scheda Voce, che riappaia:
                // qui si dice il motivo e ci si ferma.
                state = .failed(refused.reason, retrying: refused.afterwards == .retryLater)
                guard refused.afterwards == .retryLater else {
                    runTask = nil
                    return
                }
            }
            guard let delay = backoff.next() else {
                if case .failed(let reason, _) = state { state = .failed(reason, retrying: false) }
                runTask = nil
                return
            }
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    private enum Opening {
        case open(LinkConnection)
        case unreachable(String)
        case refused(Refused)
    }

    /// Gli stessi indirizzi della voce, nello stesso ordine, sempre con
    /// l'impronta salvata: il token non parte verso chi non si verifica.
    private func connect() async -> Opening {
        guard let saved = store.saved,
              let fingerprint = saved.fingerprint,
              let deviceId = saved.deviceId,
              let token = saved.token,
              let hello = try? LinkEncoding.encode(SessionHandshake(deviceId: deviceId, token: token))
        else {
            return .refused(Refused(name: Refusal.notPaired.rawValue, reason: LinkCopy.notLinked))
        }
        var sawWrongComputer = false
        for address in saved.addresses {
            guard !Task.isCancelled else { break }
            state = .connecting(address.towardPhrase)
            guard let target = await PhoneRelay.shared.resolve(address),
                  let url = target.webSocketURL, url.scheme == "wss"
            else { continue }
            let connection = LinkConnection(url: url, pin: fingerprint)
            connection.socket.resume()
            let reply: String
            do {
                reply = try await Self.firstReply(connection.socket, hello)
            } catch {
                if connection.pinMismatch { sawWrongComputer = true }
                connection.close(with: .normalClosure)
                continue
            }
            switch HandshakeReply.decode(reply) {
            case .accepted?:
                store.prefer(address)
                return .open(connection)
            case .refused(let refused)?:
                connection.close(with: .normalClosure)
                return .refused(refused)
            case .paired?, nil:
                connection.close(with: .normalClosure)
                return .refused(Refused(name: Refusal.malformed.rawValue, reason: ComputerCopy.noSession))
            }
        }
        if sawWrongComputer {
            return .refused(Refused(name: Refusal.malformed.rawValue, reason: LinkCopy.wrongComputer))
        }
        let reason = unreachableReason(in: saved.addresses, relayRefusal: PhoneRelay.shared.bridge?.lastRefusal)
            ?? LinkCopy.unreachable(saved.addresses[0])
        return .unreachable(reason)
    }

    /// La sessione è aperta: si legge chi risponde e si rilegge a intervalli,
    /// finché il socket regge.
    private func serve(_ connection: LinkConnection) async {
        self.connection = connection
        state = .open
        notice = nil
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.receiveLoop(connection.socket) }
            group.addTask { await self.refreshLoop() }
            _ = await group.next()
            group.cancelAll()
        }
    }

    private func refreshLoop() async {
        await learnRelay()
        // Serve anche all'elenco dei progetti, per dire cosa si sta creando.
        await refreshGallery()
        await refreshAccess()
        while !Task.isCancelled {
            await refresh()
            do { try await Task.sleep(for: Self.refreshEvery) } catch { return }
        }
    }

    /// Il computer dice il suo punto d'incontro di adesso: se l'ha cambiato
    /// (o tolto), l'iPhone lo ricorda per la prossima volta fuori casa.
    private func learnRelay() async {
        guard let result = try? await call("link.info") else { return }
        guard case .relay(let endpoint) = LinkInfo.parse(result),
              let saved = store.saved, saved.relay != endpoint
        else { return }
        store.save(saved.withRelay(endpoint))
    }

    /// Stato, domande in attesa, progetti. Un no di una lettura non chiude
    /// niente: resta l'ultima lettura buona.
    func refresh() async {
        if let result = try? await call("status.get") {
            status = SessionResults.status(from: result)
        }
        if let result = try? await call("interactions.list") {
            interactions = SessionResults.interactions(from: result)
            canAnswer = SessionResults.canAnswer(from: result)
        }
        if let result = try? await call("projects.list") {
            projects = SessionResults.projects(from: result)
        }
        if let result = try? await call("focus.get") {
            focus = PhoneFocus.parse(result)
        }
    }

    // MARK: - Permesso dell'agente

    /// Se da qui l'agente può lavorare. Si legge all'apertura e quando il
    /// computer dice che è cambiato (evento `agent.access`).
    func refreshAccess() async {
        guard let result = try? await call("agent.access") else { return }
        access = PhoneAgentAccess.parse(result)
    }

    /// Mette la domanda sullo schermo del computer: il sì si dà là.
    func askAccess() async {
        guard let result = await perform("agent.access.ask", [:]) else { return }
        access = PhoneAgentAccess.parse(result)
    }

    /// Porta il computer in modalità Agente; vale solo col permesso.
    func useAgent() async {
        guard let result = await perform("agent.mode", [:]) else { return }
        access = PhoneAgentAccess.parse(result)
    }

    // MARK: - Modelli

    /// Motori e modelli del computer. Li chiede solo la sezione «Modelli»:
    /// la lettura interroga Ollama, le altre schede non ne hanno bisogno.
    func refreshModels() async {
        guard isOpen else { return }
        do {
            let read = PhoneModelsState.parse(try await call("models.get"))
            let first = models == nil
            models = read
            modelsFailure = nil
            guard let last = read.last, last.id != seenOutcome else { return }
            seenOutcome = last.id
            if !first { modelsOutcome = last }
        } catch let failure as CallFailure {
            // Resta l'ultima lettura buona; il motivo serve solo senza.
            modelsFailure = failure.error.code == "unknownMethod"
                ? ModelsCopy.oldComputer : failure.error.reason
        } catch {
            modelsFailure = LinkCopy.lostLink
        }
    }

    /// Chiede al computer un'azione sui modelli. `needsConfirm` va mostrato
    /// alla persona, che può ripeterla con [force]; un no va in [notice].
    func manage(_ action: PhoneModelAction, force: Bool = false) async -> PhoneModelAnswer {
        let answer: PhoneModelAnswer
        do {
            _ = try await call(action.method, action.params(force: force))
            answer = .accepted
        } catch let failure as CallFailure {
            answer = .from(failure.error)
        } catch {
            answer = .refused(LinkCopy.lostLink)
        }
        switch answer {
        case .accepted:
            modelsOutcome = nil
            await refreshModels()
        case .refused(let reason):
            notice = reason
        case .needsConfirm:
            break
        }
        return answer
    }

    func dismissModelsOutcome() { modelsOutcome = nil }

    // MARK: - Nuovo progetto

    /// Cosa si può creare. Si rilegge ogni volta che si apre «Nuovo
    /// progetto»: il permesso si accende e si spegne dal computer.
    func refreshGallery() async {
        guard isOpen else { return }
        do {
            gallery = PhoneProjectGallery.parse(try await call("project.recipes"))
            galleryFailure = gallery == nil ? CreationCopy.oldComputer : nil
        } catch let failure as CallFailure {
            galleryFailure = failure.error.code == "unknownMethod"
                ? CreationCopy.oldComputer : failure.error.reason
        } catch {
            galleryFailure = LinkCopy.lostLink
        }
    }

    /// Crea il progetto sul computer e racconta com'è messo, fino alla fine.
    /// Annullarla non ferma il computer: il progetto si ritrova nell'elenco.
    func create(_ idea: PhoneProjectIdea, telling: @MainActor (PhoneProjectCreation) -> Void) async {
        guard isOpen else { return telling(.failed(LinkCopy.lostLink)) }
        telling(.begun)
        let id: String
        do {
            guard let begun = PhoneProjectCreation.id(in: try await call("project.create", idea.params)) else {
                return telling(.failed(nil))
            }
            id = begun
        } catch let failure as CallFailure where failure.error.code != "internal" {
            return telling(.failed(failure.error.reason))
        } catch {
            // La richiesta è partita e la risposta no: può esserci o no.
            return telling(.failed(nil))
        }
        while !Task.isCancelled {
            do {
                let now = PhoneProjectCreation.parse(
                    try await call("project.creation", PhoneProjectCreation.follow(id)))
                telling(now)
                guard case .running = now else { return await refresh() }
            } catch let failure as CallFailure where failure.error.code != "internal" {
                return telling(.failed(failure.error.reason))
            } catch {
                // Il collegamento è caduto e si rifà da solo: il computer
                // intanto va avanti.
                telling(.running(progress: nil, step: nil, waiting: true))
            }
            do { try await Task.sleep(for: Self.creationEvery) } catch { return }
        }
    }

    // MARK: - Azioni della persona

    /// Risponde a una domanda del Core con le etichette scelte. Vero se il
    /// computer l'ha presa.
    func answer(
        _ item: PhoneInteractionItem,
        picks: [String: [String]],
        texts: [String: String] = [:]
    ) async -> Bool {
        guard InteractionAnswerParams.isComplete(item, picks: picks, texts: texts) else { return false }
        return await settleInteraction(
            item,
            InteractionAnswerParams.make(id: item.id, picks: picks, texts: texts)
        )
    }

    /// «Salta»: decide l'agente.
    func skip(_ item: PhoneInteractionItem) async -> Bool {
        guard item.canSkip else { return false }
        return await settleInteraction(item, InteractionAnswerParams.skip(id: item.id))
    }

    /// «Invia» o «Non inviare» per un invio WhatsApp (`phoneDecides`): le
    /// altre approvazioni restano sul computer.
    func decide(_ item: PhoneInteractionItem, approve: Bool) async -> Bool {
        guard item.phoneDecides else { return false }
        return await settleInteraction(item, InteractionAnswerParams.decide(id: item.id, approve: approve))
    }

    /// Una delle due risposte del passaggio del browser
    /// (`HandoffCopy.giveBack`, `HandoffCopy.notNow`).
    func handBack(_ item: PhoneInteractionItem, _ label: String) async -> Bool {
        guard let question = item.questions.first?.question else { return false }
        return await answer(item, picks: [question: [label]])
    }

    /// La pagina del computer durante un passaggio, dopo [touch] se c'è.
    func browserPage(_ id: String, _ touch: BrowserTouch? = nil) async -> BrowserAnswer {
        do {
            let result: LinkJSON
            if let touch {
                result = try await call("browser.input", touch.params(id: id))
            } else {
                result = try await call("browser.view", ["id": .string(id)])
            }
            guard let page = PhoneBrowserPage.parse(result) else { return .failed(LinkCopy.lostLink) }
            return .page(page)
        } catch let failure as CallFailure {
            return failure.error.code == "gone" ? .over : .failed(failure.error.reason)
        } catch {
            return .failed(LinkCopy.lostLink)
        }
    }

    private func settleInteraction(_ item: PhoneInteractionItem, _ params: [String: LinkJSON]) async -> Bool {
        do {
            _ = try await call("interaction.answer", params)
            interactions.removeAll { $0.id == item.id }
            return true
        } catch let failure as CallFailure {
            if failure.error.code == "gone" {
                // Il computer l'ha già avuta da un'altra parte.
                interactions.removeAll { $0.id == item.id }
            }
            notice = failure.error.reason
            return false
        } catch {
            notice = LinkCopy.lostLink
            return false
        }
    }

    // MARK: - Chat

    /// Le chat di un progetto (nil = le chat libere), le più recenti prima.
    /// Nil se il computer non ha risposto.
    func chats(of project: String?) async -> [PhoneChatItem]? {
        guard let result = try? await call("chats.list", ["project": project.map(LinkJSON.string) ?? .null]) else {
            return nil
        }
        return SessionResults.chats(from: result)
    }

    /// Gli ultimi messaggi di una chat, o quelli prima di [before].
    func read(_ chat: PhoneChatRef, before: String? = nil) async -> PhoneChatPage? {
        var params = chat.params
        if let before { params["before"] = .string(before) }
        guard let result = try? await call("chat.read", params) else { return nil }
        return PhoneChatPage.parse(result)
    }

    /// Scrive nella chat: il computer la apre e risponde, la risposta arriva
    /// per eventi. Il no del computer (Core occupato…) va in [notice].
    func send(_ chat: PhoneChatRef, text: String) async -> Bool {
        guard let cleaned = ChatCompose.cleaned(text) else { return false }
        return await perform("chat.send", ChatCompose.sendParams(chat, text: cleaned)) != nil
    }

    /// Una chat nuova nel progetto (nil = chat libera).
    func newChat(in project: String?) async -> PhoneChatRef? {
        guard let result = await perform("chat.new", ["project": project.map(LinkJSON.string) ?? .null]),
              let sessionId = result["sessionId"]?.string
        else { return nil }
        return PhoneChatRef(project: project, sessionId: sessionId)
    }

    /// Ferma la risposta della chat, se è quella che il computer mostra.
    func stopChat(_ chat: PhoneChatRef) async {
        _ = await perform("chat.stop", chat.params)
    }

    /// Una richiesta della persona: il risultato, o nil col motivo in
    /// [notice].
    private func perform(_ method: String, _ params: [String: LinkJSON]) async -> LinkJSON? {
        do {
            return try await call(method, params)
        } catch let failure as CallFailure {
            notice = failure.error.reason
            return nil
        } catch {
            notice = LinkCopy.lostLink
            return nil
        }
    }

    // MARK: - Letture delle sottopagine

    /// Una lettura per una pagina: quello che c'è, o il motivo per la
    /// persona.
    func read<Value>(
        _ method: String, _ params: [String: LinkJSON] = [:], as parse: (LinkJSON) -> Value?
    ) async throws -> Value {
        let result: LinkJSON
        do {
            result = try await call(method, params)
        } catch let failure as CallFailure {
            let old = failure.error.code == "unknownMethod"
            throw ReadFailure(reason: old ? ComputerCopy.oldComputer : failure.error.reason)
        } catch {
            throw ReadFailure(reason: LinkCopy.lostLink)
        }
        guard let value = parse(result) else { throw ReadFailure(reason: ComputerCopy.oldComputer) }
        return value
    }

    /// Una lettura che appartiene a un progetto.
    func read<Value>(
        _ method: String, of project: PhoneProjectItem, _ more: [String: LinkJSON] = [:],
        as parse: (LinkJSON) -> Value?
    ) async throws -> Value {
        try await read(
            method, more.merging(["project": .string(project.path)]) { mine, _ in mine }, as: parse)
    }

    /// Il logo di un progetto, chiesto una volta sola.
    func loadLogo(of project: PhoneProjectItem) async {
        guard project.hasLogo, isOpen, logos[project.path] == nil else { return }
        guard let result = try? await call("project.logo", ["project": .string(project.path)]) else { return }
        logos[project.path] = .some(SessionResults.logo(from: result))
    }

    /// Scrive a un lavoro del progetto, lo accetta o lo ferma: torna com'è
    /// adesso, o nil col motivo in [notice].
    func thread(
        _ method: String, _ id: String, of project: PhoneProjectItem, _ more: [String: LinkJSON]
    ) async -> PhoneThreadItem? {
        let params = more.merging(["project": .string(project.path), "thread": .string(id)]) { mine, _ in mine }
        return await perform(method, params).flatMap { PhoneThreadItem.parse($0["thread"]) }
    }

    /// Un'azione su un'attività pianificata. Vero se il computer l'ha presa.
    func automation(_ method: String, _ params: [String: LinkJSON]) async -> Bool {
        await perform(method, params) != nil
    }

    // MARK: - Richieste

    func call(_ method: String, _ params: [String: LinkJSON] = [:]) async throws -> LinkJSON {
        #if DEBUG
        if let demo {
            if let answer = demo[method] { return answer }
            throw CallFailure(error: SessionError(code: "unknownMethod", reason: nil))
        }
        #endif
        guard let socket = connection?.socket else {
            throw CallFailure(error: SessionError(code: "internal", reason: ComputerCopy.noSession))
        }
        let id = nextId
        nextId += 1
        let text = try LinkEncoding.encode(SessionCall(id: id, method: method, params: params))
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: Self.callTimeout)
            guard !Task.isCancelled else { return }
            self?.settle(id, with: .failure(CallFailure(error: SessionError(code: "internal", reason: nil))))
        }
        defer { timeout.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            Task { [weak self] in
                do {
                    try await socket.send(.string(text))
                } catch {
                    self?.settle(id, with: .failure(error))
                }
            }
        }
    }

    private func settle(_ id: Int, with result: Result<LinkJSON, Error>) {
        guard let continuation = pending.removeValue(forKey: id) else { return }
        continuation.resume(with: result)
    }

    private func receiveLoop(_ socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            let message: URLSessionWebSocketTask.Message
            do {
                message = try await socket.receive()
            } catch {
                return
            }
            guard case .string(let text) = message, let frame = SessionFrame.decode(text) else { continue }
            switch frame {
            case .result(let id, let value):
                settle(id, with: .success(value))
            case .failure(let id, let error):
                settle(id, with: .failure(CallFailure(error: error)))
            case .event("agent.access", _):
                // In un compito a parte: la risposta passa da questo ciclo.
                Task { await self.refreshAccess() }
            case .event(let name, let data):
                guard let event = ChatEvent.parse(name: name, data: data) else { break }
                switch event {
                case .busy(let running):
                    if let focus { self.focus = PhoneFocus(chat: focus.chat, busy: running) }
                case .focus(let chat):
                    self.focus = PhoneFocus(chat: chat, busy: focus?.busy ?? false)
                default:
                    break
                }
                chatListener?(event)
            }
        }
    }

    /// Chiude il socket e risponde «perso» a ogni richiesta ancora aperta.
    private func drop() {
        connection?.close(with: .goingAway)
        connection = nil
        let open = pending
        pending = [:]
        for continuation in open.values {
            continuation.resume(throwing: CallFailure(error: SessionError(code: "internal", reason: LinkCopy.lostLink)))
        }
    }

    // MARK: - Aiuti

    private enum HandshakeError: Error { case timeout, unreadable }

    /// Il primo frame e la sua risposta, al più 10 s (poi si chiude il
    /// socket: è l'unico modo di sbloccare un `receive()` appeso).
    nonisolated private static func firstReply(_ socket: URLSessionWebSocketTask, _ text: String) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                try await socket.send(.string(text))
                guard case .string(let reply) = try await socket.receive() else { throw HandshakeError.unreadable }
                return reply
            }
            group.addTask {
                try await Task.sleep(for: .seconds(LinkClient.connectTimeout))
                socket.cancel(with: .goingAway, reason: nil)
                throw HandshakeError.timeout
            }
            defer { group.cancelAll() }
            guard let reply = try await group.next() else { throw HandshakeError.timeout }
            return reply
        }
    }
}
#endif
