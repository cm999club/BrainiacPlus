import Foundation

/// Perché il desktop ha detto di no. Vocabolario chiuso, uguale al desktop:
/// il telefono decide cosa fare dal nome, e mostra alla persona il `reason`
/// che il desktop ha già scritto per lei.
public enum Refusal: String, CaseIterable, Codable, Sendable {
    case notPaired
    case wrongCode
    case wrongFormat
    case malformed
    case alreadyStreaming
    case inviteInvalid
    case unknownDevice
    case notListening
    /// Troppe sessioni dati aperte: ne vale un'altra solo dopo che una si chiude.
    case sessionLimit

    /// Cosa fa il telefono dopo questo rifiuto.
    public var afterwards: AfterRefusal {
        switch self {
        case .unknownDevice:
            // Il desktop ha dimenticato questo telefono: il token non vale più.
            return .forgetCredentials
        case .alreadyStreaming, .notListening, .sessionLimit:
            // Cambia da solo appena l'altro smette o l'orecchio si accende.
            return .retryLater
        case .notPaired, .wrongCode, .wrongFormat, .malformed, .inviteInvalid:
            return .stop
        }
    }

    /// Detto quando il desktop non ha mandato un `reason` (non dovrebbe
    /// succedere, ma lo schermo non resta mai muto).
    public var fallbackMessage: String {
        switch self {
        case .notPaired:
            return "Il computer non ha telefoni collegati: collegalo inquadrando il QR in Impostazioni → Telefoni → «Collega un telefono»."
        case .wrongCode:
            return "Codice non valido: ricontrolla il codice sul computer."
        case .wrongFormat:
            return "Formato audio non accettato dal computer: aggiorna BrainiacPlus."
        case .malformed:
            return "Il computer non ha capito la richiesta: aggiorna BrainiacPlus."
        case .alreadyStreaming:
            return "Un altro dispositivo sta già trasmettendo al computer. Riprovo appena si libera."
        case .inviteInvalid:
            return "Invito scaduto o già usato: genera un nuovo QR sul computer."
        case .unknownDevice:
            return "Questo telefono è stato scollegato dal computer: collegalo di nuovo inquadrando il QR."
        case .sessionLimit:
            return "Troppe sessioni aperte con il computer: chiudi l'app sugli altri telefoni e riprova."
        case .notListening:
            return "Il computer non sta ascoltando dal telefono: in Impostazioni → Telefoni accendi l'orecchio e scegli «telefono»."
        }
    }
}

/// Cosa fare dopo un rifiuto.
public enum AfterRefusal: Equatable, Sendable {
    /// Dimentica token e deviceId: serve un QR nuovo.
    case forgetCredentials
    /// Riprova da solo con il backoff.
    case retryLater
    /// Fermati e mostra il motivo: tocca alla persona.
    case stop
}
