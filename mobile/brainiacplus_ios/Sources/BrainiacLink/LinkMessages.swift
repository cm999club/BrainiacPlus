import Foundation

/// Le costanti del protocollo. Il formato audio non è una preferenza: il
/// rilevatore di voce del desktop legge frame da 20 ms a 16 kHz mono.
public enum LinkProtocol {
    public static let version = 2
    public static let sampleRate = 16_000
    public static let channels = 1
    public static let format = "s16le"
    public static let platform = "ios"
}

// MARK: - Richieste (telefono → desktop)

/// Primo frame di un appaiamento: l'invito del QR.
/// `deviceId` presente = ri-appaiamento dello stesso telefono (il desktop
/// rinnova il token invece di creare un doppione); assente se mai collegato.
public struct PairRequest: Codable, Equatable, Sendable {
    public let v: Int
    public let type: String
    public let invite: String
    public let device: String
    public let platform: String
    public let deviceId: String?

    public init(invite: String, device: String, platform: String = LinkProtocol.platform, deviceId: String? = nil) {
        self.v = LinkProtocol.version
        self.type = "pair"
        self.invite = invite
        self.device = device
        self.platform = platform
        self.deviceId = deviceId
    }
}

/// Primo frame di una trasmissione v2: chi sono e la prova (il token).
public struct StreamRequest: Codable, Equatable, Sendable {
    public let v: Int
    public let type: String
    public let deviceId: String
    public let token: String
    public let device: String
    public let rate: Int
    public let channels: Int
    public let format: String

    public init(deviceId: String, token: String, device: String) {
        self.v = LinkProtocol.version
        self.type = "stream"
        self.deviceId = deviceId
        self.token = token
        self.device = device
        self.rate = LinkProtocol.sampleRate
        self.channels = LinkProtocol.channels
        self.format = LinkProtocol.format
    }
}

public enum LinkEncoding {
    /// JSON compatto, chiavi ordinate (stabile nei test e nei log).
    public static func encode<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Risposte (desktop → telefono)

/// Un appaiamento riuscito. Subito dopo il desktop chiude il socket (1000):
/// la trasmissione si apre su un socket nuovo.
public struct Paired: Codable, Equatable, Sendable {
    public let deviceId: String
    public let token: String
    public let desktop: String?

    public init(deviceId: String, token: String, desktop: String?) {
        self.deviceId = deviceId
        self.token = token
        self.desktop = desktop
    }
}

/// Un no del desktop. `name` è il nome grezzo (anche uno che questa
/// versione non conosce), `reason` il testo per la persona.
public struct Refused: Equatable, Sendable {
    public let name: String?
    public let reason: String

    public init(name: String?, reason: String?) {
        self.name = name
        let known = name.flatMap(Refusal.init(rawValue:))
        let trimmed = reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.reason = !trimmed.isEmpty ? trimmed : (known?.fallbackMessage ?? "Il computer ha rifiutato il collegamento.")
    }

    public var refusal: Refusal? { name.flatMap(Refusal.init(rawValue:)) }

    /// Un rifiuto sconosciuto si tratta come definitivo: meglio fermarsi e
    /// mostrare il motivo che martellare il desktop.
    public var afterwards: AfterRefusal { refusal?.afterwards ?? .stop }
}

/// La risposta al primo frame.
public enum HandshakeReply: Equatable, Sendable {
    case paired(Paired)
    case accepted
    case refused(Refused)

    /// Nil per un testo che non è una risposta leggibile.
    public static func decode(_ text: String) -> HandshakeReply? {
        guard let raw = try? JSONDecoder().decode(RawReply.self, from: Data(text.utf8)) else {
            return nil
        }
        guard raw.ok == true else {
            return .refused(Refused(name: raw.refusal, reason: raw.reason))
        }
        if raw.type == "paired" {
            guard let deviceId = raw.deviceId, !deviceId.isEmpty,
                  let token = raw.token, !token.isEmpty
            else { return nil }
            return .paired(Paired(deviceId: deviceId, token: token, desktop: raw.desktop))
        }
        return .accepted
    }

    private struct RawReply: Decodable {
        let ok: Bool?
        let type: String?
        let deviceId: String?
        let token: String?
        let desktop: String?
        let refusal: String?
        let reason: String?
    }
}

/// Gli eventi che il desktop manda dopo aver accettato il flusso.
public enum LinkEvent: Equatable, Sendable {
    /// Lo stato dell'orecchio: `listening`, `engaged`, `answering`,
    /// `unavailable`, `off`…
    case state(String)
    /// Quello che il desktop ha capito.
    case heard(String)
    /// Quello che risponde.
    case reply(String)

    /// Nil per eventi sconosciuti o malformati: non sono un motivo per
    /// chiudere l'audio.
    public static func decode(_ text: String) -> LinkEvent? {
        guard let raw = try? JSONDecoder().decode(RawEvent.self, from: Data(text.utf8)) else {
            return nil
        }
        switch raw.type {
        case "state": return raw.value.map(LinkEvent.state)
        case "heard": return raw.text.map(LinkEvent.heard)
        case "reply": return raw.text.map(LinkEvent.reply)
        default: return nil
        }
    }

    private struct RawEvent: Decodable {
        let type: String?
        let value: String?
        let text: String?
    }
}

/// Come dire a una persona lo stato dell'orecchio del desktop.
public func describeCoreState(_ state: String?) -> String {
    switch state {
    case "listening": return "In ascolto"
    case "answering": return "Sta rispondendo…"
    case "engaged": return "Conversazione aperta"
    case "unavailable": return "Orecchio non disponibile"
    case "off": return "Orecchio spento"
    default: return "Collegato"
    }
}
