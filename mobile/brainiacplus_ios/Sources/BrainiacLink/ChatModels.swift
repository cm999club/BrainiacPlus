import Foundation

// La chat col computer dall'iPhone: i messaggi di `chat.read`, gli eventi
// che il PC spinge (`chat.message`, `chat.delta`, `chat.done`, `busy`) e la
// trascrizione che li mette insieme. Come `PhoneMessage` e la vista chat
// del telefono Android (`features/phone/projects/phone_chat_view.dart`);
// solo Foundation, così si prova con `swift test` su Linux.

/// Un messaggio di una chat del computer.
public struct PhoneChatMessage: Equatable, Sendable, Identifiable {
    public let id: String
    public let role: String
    public let content: String
    public let at: Date?
    public let isError: Bool
    /// Che parte ha in una run dell'agente; nil per un messaggio normale o se
    /// il computer è di prima e non lo dice.
    public let run: RunPart?
    /// Quanto ci ha messo la risposta, in millisecondi.
    public let ms: Int?
    /// I box degli strumenti usati in un passo, già letti dal computer.
    public let boxes: [ChatBox]
    /// Una domanda già chiusa, con la risposta.
    public let record: ChatRecord?

    /// La parte di un messaggio in una run: un passo, una riga fra due passi,
    /// il resoconto che la chiude, una domanda, un messaggio aggiunto.
    public enum RunPart: String, Sendable { case step, note, report, question, added }

    public init(
        id: String, role: String, content: String, at: Date? = nil, isError: Bool = false,
        run: RunPart? = nil, ms: Int? = nil, boxes: [ChatBox] = [], record: ChatRecord? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.at = at
        self.isError = isError
        self.run = run
        self.ms = ms
        self.boxes = boxes
        self.record = record
    }

    /// Scritto dalla persona (dal PC o da un telefono).
    public var isUser: Bool { role == "user" }

    public func withContent(_ text: String) -> PhoneChatMessage {
        PhoneChatMessage(
            id: id, role: role, content: text, at: at, isError: isError, run: run, ms: ms,
            boxes: boxes, record: record)
    }

    /// Senza id non si aggiorna né si confronta: nil. Senza ruolo è del Core.
    public static func parse(_ raw: LinkJSON?) -> PhoneChatMessage? {
        guard case .object? = raw else { return nil }
        let id = raw?["id"]?.string ?? ""
        guard !id.isEmpty else { return nil }
        return PhoneChatMessage(
            id: id,
            role: raw?["role"]?.string ?? "assistant",
            content: raw?["content"]?.string ?? "",
            at: raw?["at"]?.string.flatMap(PhoneChatItem.parseISODate),
            isError: raw?["error"]?.bool == true,
            run: raw?["run"]?.string.flatMap(RunPart.init),
            ms: raw?["ms"]?.int,
            boxes: (raw?["boxes"]?.array ?? []).compactMap(ChatBox.parse),
            record: ChatRecord.parse(raw?["interaction"])
        )
    }
}

/// Una pagina di `chat.read`: gli ultimi messaggi (dal più vecchio) e se
/// ce ne sono di più vecchi.
public struct PhoneChatPage: Equatable, Sendable {
    public let messages: [PhoneChatMessage]
    public let more: Bool

    public init(messages: [PhoneChatMessage], more: Bool) {
        self.messages = messages
        self.more = more
    }

    public static func parse(_ result: LinkJSON) -> PhoneChatPage {
        PhoneChatPage(
            messages: (result["messages"]?.array ?? []).compactMap(PhoneChatMessage.parse),
            more: result["more"]?.bool == true
        )
    }
}

/// Quale chat: un progetto del computer (nil = la chat libera) e la sessione.
public struct PhoneChatRef: Hashable, Sendable {
    public let project: String?
    public let sessionId: String

    public init(project: String?, sessionId: String) {
        self.project = project
        self.sessionId = sessionId
    }

    /// Il progetto e la chat nei parametri di una richiesta; la chat libera
    /// è `project: null`, come la manda il telefono Android.
    public var params: [String: LinkJSON] {
        ["project": project.map(LinkJSON.string) ?? .null, "sessionId": .string(sessionId)]
    }

    /// La chat di un evento, o nil se l'evento non dice quale.
    public init?(event data: LinkJSON) {
        guard let sessionId = data["sessionId"]?.string, !sessionId.isEmpty else { return nil }
        self.init(project: data["project"]?.string, sessionId: sessionId)
    }
}

/// Un evento della sessione che riguarda la chat, già letto.
public enum ChatEvent: Equatable, Sendable {
    /// Un messaggio nuovo (della persona o del Core) nella chat [ref].
    case message(PhoneChatRef, PhoneChatMessage)
    /// La risposta che cresce: il testo fin qui.
    case delta(PhoneChatRef, messageId: String, text: String)
    /// La chat [ref] ha finito di rispondere.
    case done(PhoneChatRef)
    /// Il Core ha cominciato o finito di lavorare (in qualunque chat).
    case busy(Bool)
    /// L'elenco delle chat di un progetto è cambiato (nil = chat libere).
    case chatsChanged(project: String?)
    /// Il computer mostra un'altra chat.
    case focus(PhoneChatRef)

    /// Nil per un evento che non riguarda la chat, o che non si legge.
    public static func parse(name: String, data: LinkJSON) -> ChatEvent? {
        switch name {
        case "chat.message":
            guard let ref = PhoneChatRef(event: data), let message = PhoneChatMessage.parse(data["message"])
            else { return nil }
            return .message(ref, message)
        case "chat.delta":
            guard let delta = ChatDelta(data: data) else { return nil }
            return .delta(
                PhoneChatRef(project: delta.project, sessionId: delta.sessionId),
                messageId: delta.messageId,
                text: delta.text
            )
        case "chat.done":
            return PhoneChatRef(event: data).map(ChatEvent.done)
        case "busy":
            guard let running = data["running"]?.bool else { return nil }
            return .busy(running)
        case "chats.changed":
            return .chatsChanged(project: data["project"]?.string)
        case "focus.changed":
            return PhoneChatRef(event: data).map(ChatEvent.focus)
        default:
            return nil
        }
    }
}

/// I messaggi di una chat aperta sull'iPhone: l'ultima lettura più quello
/// che è arrivato per eventi dopo. Pura: la vista la tiene e la ridisegna.
public struct ChatTranscript: Equatable, Sendable {
    public private(set) var messages: [PhoneChatMessage] = []
    /// Ci sono messaggi più vecchi di quelli letti.
    public private(set) var more = false
    /// Gli id arrivati per eventi che nessuna lettura ha ancora confermato:
    /// la risposta che cresce, prima che il PC la salvi.
    private var live: Set<String> = []

    public init() {}

    /// Una lettura nuova degli ultimi messaggi. Quello che è arrivato per
    /// eventi e la lettura non ha ancora (la risposta a metà) resta in fondo.
    public mutating func load(_ page: PhoneChatPage) {
        let read = Set(page.messages.map(\.id))
        let pending = messages.filter { live.contains($0.id) && !read.contains($0.id) }
        // Più vecchi di quelli già caricati: si tengono anche loro, se la
        // persona li aveva chiesti con «Messaggi precedenti».
        let firstRead = page.messages.first?.id
        var older: [PhoneChatMessage] = []
        if let firstRead, let at = messages.firstIndex(where: { $0.id == firstRead }) {
            older = Array(messages[..<at])
        }
        messages = older + page.messages + pending
        if older.isEmpty { more = page.more }
        live.subtract(read)
    }

    /// I messaggi prima del primo che si ha («Messaggi precedenti»).
    public mutating func prepend(_ page: PhoneChatPage) {
        let known = Set(messages.map(\.id))
        messages = page.messages.filter { !known.contains($0.id) } + messages
        more = page.more
    }

    /// L'id del messaggio più vecchio che si ha: il `before` della lettura
    /// precedente.
    public var oldestId: String? { messages.first?.id }

    /// Un messaggio arrivato per evento: nuovo in fondo, o al posto di quello
    /// con lo stesso id.
    public mutating func receive(_ message: PhoneChatMessage) {
        live.insert(message.id)
        if let at = messages.firstIndex(where: { $0.id == message.id }) {
            messages[at] = message
        } else {
            messages.append(message)
        }
    }

    /// Il testo fin qui di un messaggio. Un id che non si conosce ancora (il
    /// `chat.message` si è perso) diventa un messaggio del Core.
    public mutating func apply(messageId: String, text: String) {
        live.insert(messageId)
        if let at = messages.firstIndex(where: { $0.id == messageId }) {
            messages[at] = messages[at].withContent(text)
        } else {
            messages.append(PhoneChatMessage(id: messageId, role: "assistant", content: text))
        }
    }
}

/// Le regole del campo di scrittura della chat.
public enum ChatCompose {
    /// Il testo da mandare, o nil se è vuoto.
    public static func cleaned(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// I parametri di `chat.send`.
    public static func sendParams(_ ref: PhoneChatRef, text: String) -> [String: LinkJSON] {
        var params = ref.params
        params["text"] = .string(text)
        return params
    }
}

/// Le frasi della chat sull'iPhone.
public enum ChatCopy {
    public static let freeChat = "Chat libera"
    public static let newChat = "Nuova chat"
    public static let empty = "Nessun messaggio ancora. Scrivi qui sotto: il computer apre questa chat e risponde."
    public static let running = "Sta rispondendo…"
    public static let busy = "Il Core sta lavorando: aspetta che finisca."
    public static let placeholder = "Scrivi al Core…"
    public static let older = "Messaggi precedenti"
    public static let noChats = "Nessuna chat. Toccane una nuova per cominciare."
    public static let onComputer = "aperta sul computer"
    /// Cosa vuol dire scrivere da qui, una volta sola sotto il campo.
    public static let moves = "Quando scrivi, il computer apre questa chat."

    /// La riga di una chat nell'elenco.
    public static func subtitle(_ chat: PhoneChatItem, now: Date = Date()) -> String {
        var parts: [String] = []
        if chat.running { parts.append(running) }
        if let at = chat.updatedAt { parts.append(since(at, now: now)) }
        return parts.joined(separator: " · ")
    }

    /// «5 min fa», come la dice una persona (come `sinceLabel` su Android).
    public static func since(_ at: Date, now: Date) -> String {
        let gap = max(0, now.timeIntervalSince(at))
        let minutes = Int(gap / 60)
        if minutes < 1 { return "adesso" }
        if minutes < 60 { return "\(minutes) min fa" }
        let hours = minutes / 60
        if hours < 24 { return hours == 1 ? "1 ora fa" : "\(hours) ore fa" }
        let days = hours / 24
        return days == 1 ? "ieri" : "\(days) giorni fa"
    }
}

/// Dove il computer è adesso: `focus.get`.
public struct PhoneFocus: Equatable, Sendable {
    public let chat: PhoneChatRef?
    public let busy: Bool
    /// Il compito in corso legge i messaggi che arrivano mentre lavora. Un
    /// computer di prima non lo dice: si aspetta che finisca.
    public let readsWhileWorking: Bool

    public init(chat: PhoneChatRef?, busy: Bool, readsWhileWorking: Bool = false) {
        self.chat = chat
        self.busy = busy
        self.readsWhileWorking = readsWhileWorking
    }

    public static func parse(_ result: LinkJSON) -> PhoneFocus {
        PhoneFocus(
            chat: PhoneChatRef(event: result),
            busy: result["busy"]?.bool == true,
            readsWhileWorking: result["readsWhileWorking"]?.bool == true
        )
    }
}

/// Cosa può fare l'agente da questo dispositivo, come lo dice il computer:
/// `agent.access` (e le risposte ad `agent.access.ask` e `agent.mode`).
public struct PhoneAgentAccess: Equatable, Sendable {
    /// «Può far lavorare l'agente» è acceso per questo dispositivo.
    public let allowed: Bool
    /// `chat`, `plan` o `agent`: la modalità del computer.
    public let mode: String
    /// La domanda è sullo schermo del computer adesso.
    public let asking: Bool
    /// L'ultima domanda è finita senza un sì.
    public let refused: Bool

    /// Quello che si scrive da qui fa lavorare l'agente.
    public var works: Bool { allowed && mode == "agent" }

    public static func parse(_ result: LinkJSON) -> PhoneAgentAccess {
        PhoneAgentAccess(
            allowed: result["allowed"]?.bool == true,
            mode: result["mode"]?.string ?? "agent",
            asking: result["asking"]?.bool == true,
            refused: result["refused"]?.bool == true
        )
    }
}

/// Le frasi del permesso, le stesse di Android (`pac…` in `app_it.arb`).
public enum AccessCopy {
    public static let title = "Da qui il Core parla soltanto"
    public static let body = "Per usare i programmi e creare file serve il tuo sì sul computer."
    public static let ask = "Chiedi il permesso"
    public static let waitTitle = "Guarda il computer"
    public static let waitBody = "C'è una domanda sullo schermo: scegli «Consenti»."
    public static let noTitle = "Dal computer non è arrivato il sì"
    public static let askAgain = "Chiedi di nuovo"
    public static let chatTitle = "Il computer è in modalità Chat"
    public static let planTitle = "Il computer è in modalità Piano"
    public static let modeBody = "Così risponde o propone, ma non crea niente."
    public static let useAgent = "Passa ad Agente"
    public static let readyTitle = "Ora l'agente può lavorare"
    public static let readyBody = "Rimanda la richiesta di prima e la esegue sul computer."
    public static let resend = "Rimanda la richiesta"
}
