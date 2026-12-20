import Foundation

// La sessione dati: accanto al flusso audio, sullo stesso :9465 TLS, un
// socket che porta richieste e risposte JSON ed eventi spinti dal desktop.
// Si autentica col token del dispositivo come `stream`, ma non trasmette
// audio. Le fixture `session_*.json` sono il protocollo: le leggono i test
// Dart del desktop e questi.

// MARK: - JSON libero

/// Un valore JSON qualunque. I parametri e i risultati della sessione sono
/// aperti (progetti, chat, messaggi): il telefono li legge dove li usa.
public enum LinkJSON: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([LinkJSON])
    case object([String: LinkJSON])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([LinkJSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: LinkJSON].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value):
            // Un intero resta intero: `7`, non `7.0`.
            if value.rounded() == value, abs(value) < 9_007_199_254_740_992 {
                try container.encode(Int64(value))
            } else {
                try container.encode(value)
            }
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    public subscript(key: String) -> LinkJSON? {
        if case .object(let object) = self { return object[key] }
        return nil
    }

    public var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    /// Solo un numero intero: `7.5` non è un id.
    public var int: Int? {
        if case .number(let value) = self, value.rounded() == value { return Int(value) }
        return nil
    }

    public var array: [LinkJSON]? {
        if case .array(let values) = self { return values }
        return nil
    }
}

// MARK: - Telefono → desktop

/// Primo frame di una sessione dati: chi sono e la prova (il token). Niente
/// formato audio: la sessione non trasmette.
public struct SessionHandshake: Codable, Equatable, Sendable {
    public let v: Int
    public let type: String
    public let deviceId: String
    public let token: String

    public init(deviceId: String, token: String) {
        self.v = LinkProtocol.version
        self.type = "session"
        self.deviceId = deviceId
        self.token = token
    }
}

/// Una richiesta: `id` per riconoscere la risposta, anche se ne partono
/// due insieme e tornano invertite.
public struct SessionCall: Encodable, Equatable, Sendable {
    public let id: Int
    public let method: String
    public let params: [String: LinkJSON]

    public init(id: Int, method: String, params: [String: LinkJSON] = [:]) {
        self.id = id
        self.method = method
        self.params = params
    }
}

// MARK: - Desktop → telefono

/// Il no del desktop a una richiesta. `code` è il vocabolario chiuso del
/// desktop (`busy`, `badProject`, `badSession`, `badText`, `unknownMethod`,
/// `internal`); `reason` la frase per la persona, mai vuota.
public struct SessionError: Equatable, Sendable {
    public let code: String
    public let reason: String

    public init(code: String, reason: String?) {
        self.code = code
        let trimmed = reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.reason = !trimmed.isEmpty ? trimmed : SessionError.fallback(for: code)
    }

    /// Il Core sta lavorando: il campo si blocca finché non finisce.
    public var isBusy: Bool { code == "busy" }

    private static func fallback(for code: String) -> String {
        switch code {
        case "busy": return "Il Core sta lavorando: aspetta che finisca."
        case "internal": return "Il computer ha avuto un problema: riprova fra poco."
        case "unknownMethod": return "Il computer non sa fare questa richiesta: aggiorna BrainiacPlus."
        default: return "Il computer non ha potuto."
        }
    }
}

/// Un frame della sessione, dopo l'handshake.
public enum SessionFrame: Equatable, Sendable {
    /// La risposta riuscita a una richiesta.
    case result(id: Int, value: LinkJSON)
    /// Il no a una richiesta.
    case failure(id: Int, error: SessionError)
    /// Un evento spinto (senza id): `chat.delta`, `focus.changed`…
    case event(name: String, data: LinkJSON)

    /// Nil per un testo che non è un frame di questo protocollo. Un evento
    /// che questa versione non conosce è comunque un evento: si ignora più
    /// in alto, non è un motivo per chiudere la sessione.
    public static func decode(_ text: String) -> SessionFrame? {
        guard let json = try? JSONDecoder().decode(LinkJSON.self, from: Data(text.utf8)),
              case .object = json
        else { return nil }
        if let name = json["event"]?.string {
            return .event(name: name, data: json["data"] ?? .object([:]))
        }
        guard let id = json["id"]?.int, let ok = json["ok"]?.bool else { return nil }
        if ok {
            return .result(id: id, value: json["result"] ?? .object([:]))
        }
        return .failure(
            id: id,
            error: SessionError(
                code: json["error"]?.string ?? "internal",
                reason: json["reason"]?.string
            )
        )
    }
}

// MARK: - Eventi tipizzati

/// La risposta che cresce sul desktop: il testo fin qui di un messaggio.
/// `project` nil = la chat libera.
public struct ChatDelta: Equatable, Sendable {
    public let project: String?
    public let sessionId: String
    public let messageId: String
    public let text: String

    public init?(data: LinkJSON) {
        guard let sessionId = data["sessionId"]?.string,
              let messageId = data["messageId"]?.string,
              let text = data["text"]?.string
        else { return nil }
        self.project = data["project"]?.string
        self.sessionId = sessionId
        self.messageId = messageId
        self.text = text
    }
}
