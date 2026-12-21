import Foundation

// Il punto d'incontro (relay v1), dal lato dell'iPhone. Stesso protocollo
// di `lib/core/services/device_link/relay/` sul desktop e su Android:
// un Worker Cloudflare accoppia il computer e il telefono e copia byte.
// Dentro viaggia il TLS di sempre, verificato sull'impronta del QR: il
// relay non legge e non può fingersi il computer.
// Spec: docs/superpowers/specs/2026-12-08-device-relay-cloudflare-design.md

/// L'indirizzo finto che, fra quelli da provare, sta per «il punto
/// d'incontro». Dominio `.invalid`: nessun risolutore lo risolve mai. Nel
/// momento del collegamento l'app lo sostituisce col ponte locale
/// (`127.0.0.1:<porta>`), come Android.
public let relayMarker = HostPort(host: "relay.brainiac.invalid", port: 1)

/// Il segnaposto della strada diretta (WebRTC). L'iPhone non la fa ancora:
/// lo riconosce solo per saltarlo.
public let directMarker = HostPort(host: "direct.brainiac.invalid", port: 1)

public extension HostPort {
    /// Vero per i due segnaposto: non sono indirizzi da mostrare né da
    /// aprire così come sono.
    var isMarker: Bool { self == relayMarker || self == directMarker }

    /// Dove va il collegamento, come lo dice lo schermo («Mi collego
    /// al punto d'incontro…», «Mi collego a 192.168.1.20:9465…»): il
    /// segnaposto ha un nome da persona, ogni altro indirizzo è `host:porta`.
    var towardPhrase: String {
        switch self {
        case relayMarker: return "al punto d'incontro"
        case directMarker: return "alla strada diretta"
        default: return "a \(description)"
        }
    }
}

/// Il motivo da dire quando nessun indirizzo ha portato al computer: quello
/// del punto d'incontro se ha risposto con un no (computer non collegato,
/// stanza sconosciuta, troppo pieno), altrimenti «non raggiungo», nominando
/// il primo indirizzo di casa. Nil solo per una lista vuota.
public func unreachableReason(in addresses: [HostPort], relayRefusal: Int?) -> String? {
    if addresses.contains(relayMarker), let status = relayRefusal,
       let reason = RelayStatus.reason(for: status) {
        return reason
    }
    guard let address = unansweredAddress(in: addresses) else { return nil }
    return LinkCopy.unreachable(address, viaRelay: addresses.contains(relayMarker))
}

/// Una stanza: 128 bit casuali, 22 caratteri base64url.
func isRelayRoom(_ room: String) -> Bool {
    room.unicodeScalars.count == 22 && room.unicodeScalars.allSatisfy(isBase64URLScalar)
}

private func isBase64URLScalar(_ scalar: Unicode.Scalar) -> Bool {
    ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar)
        || ("0"..."9").contains(scalar) || scalar == "-" || scalar == "_"
}

/// Dove sta la stanza del computer: la base del relay e l'id.
public struct RelayEndpoint: Codable, Hashable, Sendable {
    /// Solo `https` (o `http` verso il loopback, per `wrangler dev`), senza
    /// credenziali, query o frammento; senza «/» in fondo.
    public let base: String
    public let room: String

    /// Nil se uno dei due non è valido: l'indirizzo arriva da un QR, e un
    /// QR può venire da chiunque.
    public init?(base: String?, room: String?) {
        guard let rawBase = base, let room, isRelayRoom(room),
              let parsed = Self.parseBase(rawBase)
        else { return nil }
        self.base = parsed
        self.room = room
    }

    /// Codable rilegge con le stesse regole: un salvataggio storto vale come
    /// assente, mai come un indirizzo qualsiasi.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let valid = RelayEndpoint(
            base: try container.decode(String.self, forKey: .base),
            room: try container.decode(String.self, forKey: .room)
        ) else {
            throw DecodingError.dataCorruptedError(
                forKey: .base, in: container, debugDescription: "punto d'incontro non valido"
            )
        }
        self = valid
    }

    private enum CodingKeys: String, CodingKey { case base, room }

    static func parseBase(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil
        else { return nil }
        let loopback = host == "127.0.0.1" || host == "localhost"
        guard scheme == "https" || (scheme == "http" && loopback) else { return nil }
        var path = components.path
        if path.hasSuffix("/") { path.removeLast() }
        var clean = URLComponents()
        clean.scheme = scheme
        clean.host = host
        clean.port = components.port
        clean.path = path
        return clean.string
    }

    /// Il WebSocket con cui il telefono apre un flusso nuovo verso il
    /// computer: `wss://…/v1/rooms/<stanza>/connect`.
    public var connectURL: URL? {
        guard var components = URLComponents(string: base) else { return nil }
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        components.path += "/v1/rooms/\(room)/connect"
        return components.url
    }
}

/// Cosa vuol dire uno stato HTTP del relay invece del WebSocket, per la
/// persona. Gli stessi casi del desktop (`RelayHttpStatus`).
public enum RelayStatus {
    public static func reason(for statusCode: Int) -> String? {
        switch statusCode {
        case 503: return LinkCopy.relayHostOffline
        case 404: return LinkCopy.relayWrongRoom
        case 429: return LinkCopy.relayBusy
        default: return nil
        }
    }
}
