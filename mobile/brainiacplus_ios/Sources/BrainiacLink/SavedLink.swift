import Foundation

/// Il collegamento ricordato fra un avvio e l'altro.
///
/// Il token è un segreto: nell'app sta nel Portachiavi, mai in
/// UserDefaults (`LinkStore` salva una copia senza token). Qui è un campo
/// solo perché il modello sia completo e testabile.
public struct SavedLink: Codable, Equatable, Sendable {
    public var host: String
    public var port: Int
    /// Tutti gli indirizzi da provare, il primo è quello che ha funzionato
    /// l'ultima volta.
    public var candidates: [HostPort]
    public var deviceId: String?
    public var token: String?
    /// Il codice di un QR v1: niente appaiamento, si trasmette con questo.
    public var legacyCode: String?
    /// Come si chiama il computer (dalla risposta `paired`).
    public var desktopName: String?
    /// L'impronta del certificato del computer (dal QR). Senza, le
    /// credenziali non valgono: non c'è modo di sapere a chi si mandano.
    /// Opzionale nel JSON: un collegamento salvato prima del TLS si legge
    /// ancora, e risulta da ricollegare.
    public var fingerprint: String?
    /// Il punto d'incontro del computer: la strada fuori casa. Opzionale
    /// nel JSON: un collegamento salvato prima si legge ancora, senza.
    public var relay: RelayEndpoint?

    public init(
        host: String,
        port: Int,
        candidates: [HostPort],
        deviceId: String? = nil,
        token: String? = nil,
        legacyCode: String? = nil,
        desktopName: String? = nil,
        fingerprint: String? = nil,
        relay: RelayEndpoint? = nil
    ) {
        self.host = host
        self.port = port
        self.candidates = candidates
        self.deviceId = deviceId
        self.token = token
        self.legacyCode = legacyCode
        self.desktopName = desktopName
        self.fingerprint = Fingerprint.validated(fingerprint)
        self.relay = relay
    }

    /// Da un link letto: un v1 si ricorda col suo codice, un v2 aspetta
    /// l'appaiamento per avere deviceId e token. L'impronta viene dal link
    /// nuovo, mai da quello di prima: è il QR appena inquadrato a dire di
    /// quale computer fidarsi.
    public init(link: PairingLink, previous: SavedLink? = nil) {
        self.init(
            host: link.host,
            port: link.port,
            candidates: link.candidates,
            // Lo stesso iPhone che si ricollega tiene il suo id: il desktop
            // rinnova il token invece di creare un doppione.
            deviceId: previous?.deviceId,
            token: nil,
            legacyCode: link.code,
            desktopName: previous?.desktopName,
            fingerprint: link.fingerprint,
            relay: link.relay
        )
    }

    /// Vero se l'impronta del computer è nota: le credenziali valgono solo
    /// insieme a lei.
    public var hasFingerprint: Bool { Fingerprint.validated(fingerprint) != nil }

    /// Vero se si può trasmettere senza un nuovo QR: servono credenziali e
    /// l'impronta del computer a cui mandarle.
    public var canStream: Bool {
        guard hasFingerprint else { return false }
        if let deviceId, !deviceId.isEmpty, let token, !token.isEmpty { return true }
        return false
    }

    /// Gli indirizzi da provare, mai vuoto.
    public var addresses: [HostPort] {
        candidates.isEmpty ? [HostPort(host: host, port: port)] : candidates
    }

    /// Il primo frame della trasmissione: v2 se c'è un token, nil se serve un
    /// QR. Un codice vecchio non si trasmette: il PC rifiuta il v1. Nil anche
    /// quando manca l'impronta: un segreto non si prepara per un computer che
    /// non si sa verificare.
    public func streamHandshake(deviceName: String) throws -> String? {
        guard hasFingerprint else { return nil }
        if let deviceId, !deviceId.isEmpty, let token, !token.isEmpty {
            return try LinkEncoding.encode(StreamRequest(deviceId: deviceId, token: token, device: deviceName))
        }
        return nil
    }

    /// Dopo un appaiamento riuscito: token nuovo, codice vecchio dimenticato.
    public mutating func apply(_ paired: Paired) {
        deviceId = paired.deviceId
        token = paired.token
        legacyCode = nil
        if let desktop = paired.desktop, !desktop.isEmpty { desktopName = desktop }
    }

    /// Dopo un appaiamento riuscito, con l'impronta del certificato che ha
    /// risposto. Se il QR portava già un'impronta, resta quella (la
    /// connessione l'ha verificata). Se non c'era — appaiamento scritto a
    /// mano — si adotta quella vista: fiducia al primo uso, come Android, e
    /// da qui ogni trasmissione la pretende.
    public mutating func apply(_ paired: Paired, seenFingerprint: String?) {
        apply(paired)
        if !hasFingerprint {
            fingerprint = Fingerprint.validated(seenFingerprint)
        }
    }

    /// Dopo `unknownDevice`: il desktop non ci conosce più. L'impronta
    /// resta, come l'indirizzo: è l'identità del computer, non un segreto.
    public mutating func forgetCredentials() {
        deviceId = nil
        token = nil
        legacyCode = nil
    }

    /// Mette per primo l'indirizzo che ha appena funzionato. Il punto
    /// d'incontro resta in fondo: a casa vince sempre la strada diretta, e
    /// fuori casa gli indirizzi di casa falliscono in fretta.
    public mutating func prefer(_ address: HostPort) {
        guard !address.isMarker else { return }
        var list = addresses
        list.removeAll { $0 == address }
        list.insert(address, at: 0)
        candidates = list
    }

    /// Lo stesso collegamento col punto d'incontro `next` (o senza, se nil),
    /// come l'ha detto il computer in una sessione autenticata (`link.info`):
    /// chi si è collegato prima che il computer ne avesse uno lo impara qui,
    /// senza un QR nuovo. Senza impronta e credenziali niente cambia: dal
    /// relay il telefono non saprebbe con chi parla.
    public func withRelay(_ next: RelayEndpoint?) -> SavedLink {
        guard canStream else { return self }
        var copy = self
        copy.relay = next
        var list = addresses.filter { !$0.isMarker }
        if next != nil { list.append(relayMarker) }
        copy.candidates = list
        return copy
    }

    /// Copia senza segreti, per UserDefaults.
    public var withoutToken: SavedLink {
        var copy = self
        copy.token = nil
        return copy
    }
}
