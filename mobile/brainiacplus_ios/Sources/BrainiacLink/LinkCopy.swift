import Foundation

/// Le frasi che il telefono dice da sé (quelle del desktop arrivano già
/// scritte nel `reason` dei rifiuti). Tono del progetto: cosa è successo e
/// cosa fare.
public enum LinkCopy {
    /// Il QR porta ogni indirizzo del computer, quello di casa per primo: per
    /// un 100.x l'iPhone è fuori casa senza Tailscale (in casa basta la
    /// Wi-Fi), per un indirizzo di casa l'app è chiusa sul computer, la Wi-Fi
    /// è un'altra o manca il permesso «Rete locale».
    public static func unreachable(_ address: HostPort) -> String {
        if isTailnetAddress(address.host) {
            return "Non riesco a raggiungere \(address), l'indirizzo Tailscale del computer. "
                + "Fuori casa questo iPhone deve avere Tailscale acceso, con lo stesso account del computer. "
                + "In casa basta la stessa Wi-Fi e il permesso «Rete locale» per questa app: "
                + "se non si collega, inquadra di nuovo il QR. Sul computer BrainiacPlus deve essere aperto."
        }
        return "Non riesco a raggiungere \(address). Sul computer controlla che BrainiacPlus sia aperto; "
            + "sull'iPhone che sia sulla stessa Wi-Fi e che questa app abbia il permesso "
            + "«Rete locale» (Impostazioni → Privacy e sicurezza → Rete locale). "
            + "Fuori casa serve Tailscale acceso sull'iPhone, con lo stesso account del computer."
    }

    public static let lostLink =
        "Collegamento col computer perso: è stato chiuso, riavviato, o la rete è cambiata. Riprovo da solo."

    public static let gaveUp =
        "Ho smesso di riprovare: premi «Parla» quando il computer è di nuovo pronto."

    public static let micLost =
        "Il microfono si è interrotto: probabilmente una chiamata o un'altra app lo sta usando. "
        + "Chiudila e premi «Parla»."

    public static let micDenied =
        "Il permesso del microfono è negato. Concedilo da Impostazioni → BrainiacPlus → Microfono, poi premi «Parla»."

    public static let unexpectedReply =
        "Il computer ha risposto in un modo che non capisco: aggiorna BrainiacPlus sul computer e sull'iPhone."

    public static let notLinked =
        "Prima collega questo iPhone: inquadra il QR del computer."

    public static let notALink =
        "Questo non è un collegamento di BrainiacPlus: inquadra il QR in Impostazioni → Telefoni sul computer."

    public static let badAddress =
        "Indirizzo non valido: scrivilo come 192.168.1.20:9465 (se ometti la porta uso la 9465)."

    public static let legacyLink =
        "Questo QR è della versione di prima di BrainiacPlus: aggiorna l'app sul computer e genera un QR nuovo."

    /// Un QR senza impronta (o con un'impronta malformata): non c'è modo di
    /// verificare il computer, quindi non si segue.
    public static let noFingerprint =
        "Questo QR non porta l'impronta del computer: aggiorna BrainiacPlus sul computer e genera un QR nuovo."

    /// Il certificato presentato non è quello del QR: il TLS si è rotto
    /// prima che partisse qualunque segreto.
    public static let wrongComputer =
        "Il computer risponde con un certificato diverso da quello del QR: non è il computer che hai collegato. "
        + "Ricollega l'iPhone inquadrando il QR."

    /// Un link arrivato da fuori dall'app (Fotocamera, pagina web) chiede
    /// conferma: chiunque può pubblicare un link `brainiacplus://` che punta
    /// al proprio computer.
    public static func confirmLink(_ host: String) -> String {
        "Collegarsi al computer \(host)? Fallo solo se è il QR che vedi adesso sul tuo computer."
    }

    public static let busyStreaming =
        "Sto già trasmettendo: premi «Ferma» prima di collegare un altro computer."
}

/// Quanto tenere zitto il microfono mentre l'iPhone legge una risposta:
/// stima larga (meglio un secondo di sordità che il computer che sente la
/// sua stessa voce e si risponde), riaperto prima se la sintesi finisce.
public enum SpeechTiming {
    public static func estimate(_ text: String) -> TimeInterval {
        let ms = 800 + text.trimmingCharacters(in: .whitespacesAndNewlines).count * 75
        return TimeInterval(min(max(ms, 0), 90_000)) / 1000
    }

    /// Sordità tenuta dopo l'ultima parola, per l'eco della stanza.
    public static let echoTail: TimeInterval = 0.4
}
