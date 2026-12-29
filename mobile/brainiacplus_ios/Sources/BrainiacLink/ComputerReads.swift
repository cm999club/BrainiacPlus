import Foundation

// Quello che la scheda «Computer» dell'iPhone legge dalla sessione dati, e
// le frasi con cui lo dice. Dart puro sul lato Android (`features/phone/
// home/`); qui solo Foundation, così si prova con `swift test` su Linux.

/// La risposta di `link.info`: le strade del computer per un telefono già
/// collegato. `unknown` se la risposta non porta la chiave `relay` (un
/// computer di prima): non si toglie niente.
public enum LinkInfo: Equatable, Sendable {
    case unknown
    case relay(RelayEndpoint?)

    public static func parse(_ result: LinkJSON) -> LinkInfo {
        guard case .object(let object) = result, let raw = object["relay"] else { return .unknown }
        return .relay(RelayEndpoint(base: raw["base"]?.string, room: raw["room"]?.string))
    }
}

/// I parametri di `interaction.answer` per una domanda: per ogni domanda le
/// etichette scelte e, dove c'è «Altro…», il testo scritto. Il computer
/// rifiuta un'etichetta che non è fra le opzioni e un testo dove «Altro…»
/// non c'è (`answerFromPhone`), quindi qui non si inventa niente.
public enum InteractionAnswerParams {
    /// Il testo di «Altro…» più lungo che il computer prende
    /// (`maxPhoneAnswerText`).
    public static let maxText = 1000

    public static func make(
        id: String,
        picks: [String: [String]],
        texts: [String: String] = [:]
    ) -> [String: LinkJSON] {
        var choices: [String: LinkJSON] = [:]
        for (question, labels) in picks where !labels.isEmpty {
            choices[question] = .array(labels.map(LinkJSON.string))
        }
        var params: [String: LinkJSON] = ["id": .string(id), "choices": .object(choices)]
        let written = cleanedTexts(texts)
        if !written.isEmpty {
            params["texts"] = .object(written.mapValues(LinkJSON.string))
        }
        return params
    }

    /// Un'approvazione che il telefono può decidere (l'invio WhatsApp):
    /// «Invia» è `approve: true`, «Non inviare» `false`.
    public static func decide(id: String, approve: Bool) -> [String: LinkJSON] {
        ["id": .string(id), "approve": .bool(approve)]
    }

    /// «Salta»: decide l'agente.
    public static func skip(id: String) -> [String: LinkJSON] {
        ["id": .string(id), "skipped": .bool(true)]
    }

    /// Vero se questa domanda ha una risposta che il computer prende.
    public static func isAnswered(_ question: PhoneQuestionItem, picks: [String], text: String?) -> Bool {
        let labels = Set(question.options.map(\.label))
        guard picks.allSatisfy(labels.contains), question.multiSelect || picks.count <= 1 else { return false }
        if let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return question.allowText && text.count <= maxText
        }
        return !picks.isEmpty
    }

    /// I testi senza spazi ai bordi, senza quelli vuoti.
    static func cleanedTexts(_ texts: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        for (question, text) in texts {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { out[question] = trimmed }
        }
        return out
    }

    /// Vero se ogni domanda ha una risposta: una scelta fra le opzioni (una
    /// sola dove non è multipla) o un testo dove «Altro…» c'è. Un testo oltre
    /// [maxText] non parte.
    public static func isComplete(
        _ item: PhoneInteractionItem,
        picks: [String: [String]],
        texts: [String: String] = [:]
    ) -> Bool {
        guard item.answerable else { return false }
        return item.questions.allSatisfy {
            isAnswered($0, picks: picks[$0.question] ?? [], text: texts[$0.question])
        }
    }
}

/// Le frasi della scheda «Computer».
public enum ComputerCopy {
    public static let chatOnComputer = "La chat aperta sul computer"
    public static let freeChats = "Chat libere"
    public static let coreAsks = "Il Core ti chiede"
    public static let confirmWhatsApp = "Invio WhatsApp da confermare"
    public static let pickMany = "Puoi sceglierne più di una."
    public static let recommended = "Consigliata"
    public static let preview = "Anteprima"
    public static let skip = "Salta"
    public static let next = "Avanti"
    public static let back = "Indietro"
    public static let send = "Invia risposta"
    public static let otherAnswer = "Altro… scrivi la tua risposta"
    public static let readOnlyAnswers = "Da questo \(ThisDevice.name) le domande si leggono soltanto: per rispondere, accendi «Può far lavorare l'agente» nel pannello Telefoni del computer."

    public static let readOnlyThreads = "Da questo \(ThisDevice.name) i lavori si guardano soltanto: per accettarli o fermarli, accendi «Può far lavorare l'agente» nel pannello Telefoni del computer."

    /// L'ultima parte di un percorso di progetto, o nil.
    public static func projectName(_ path: String?) -> String? {
        guard let path, let last = path.split(separator: "/").last, !last.isEmpty else { return nil }
        return String(last)
    }

    public static func core(_ status: PhoneStatusItem) -> String {
        guard status.busy else { return "Il Core è libero." }
        if let name = projectName(status.project) { return "Il Core sta lavorando su \(name)." }
        return "Il Core sta lavorando."
    }

    public static func engine(_ engine: PhoneEngineItem?) -> String? {
        guard let engine else { return nil }
        var parts: [String] = []
        if let model = engine.model, !model.isEmpty { parts.append(model) }
        if engine.busy, let rate = engine.tokensPerSecond, rate > 0 {
            parts.append("\(Int(rate.rounded())) token/s")
        }
        parts.append(engine.busy ? "sta rispondendo" : "fermo")
        return parts.joined(separator: " · ")
    }

    /// «CPU 42 % · memoria 67 % · disco 55 %», solo con le letture che ci sono.
    public static func machine(_ status: PhoneStatusItem) -> String? {
        let parts = [("CPU", status.cpu), ("memoria", status.memory), ("disco", status.disk)]
            .compactMap { label, value in value.map { "\(label) \($0) %" } }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Internet del computer, in parole: il colore del pallino non basta.
    public static func internet(_ internet: PhoneInternet) -> String {
        switch internet {
        case .online: return "Computer · Internet funziona"
        case .connected: return "Computer · Collegato alla rete"
        case .limited: return "Computer · Collegato alla rete, ma internet non risponde"
        case .offline: return "Computer · Senza rete"
        }
    }

    public static let internetDropped = "Computer senza rete"

    public static func agentStatus(_ status: String) -> String {
        switch status {
        case "running": return "al lavoro"
        case "queued", "pending": return "in coda"
        case "paused": return "in pausa"
        case "done", "completed": return "finito"
        case "failed", "error": return "fallito"
        case "cancelled", "stopped": return "fermato"
        default: return status
        }
    }

    public static let approvalOnComputer = "Le approvazioni si danno sul computer."

    public static let oldComputer =
        "Il computer non manda ancora questa pagina: aggiorna BrainiacPlus sul computer."

    public static let noSession =
        "Il computer non risponde alla sessione dati: aggiorna BrainiacPlus sul computer, o riprova fra poco."
}
