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

/// I parametri di `interaction.answer` per una domanda a scelta: per ogni
/// domanda, le etichette scelte. Il computer rifiuta un'etichetta che non è
/// fra le opzioni (`answerFromPhone`), quindi qui non si inventa niente.
public enum InteractionAnswerParams {
    public static func make(id: String, picks: [String: [String]]) -> [String: LinkJSON] {
        var choices: [String: LinkJSON] = [:]
        for (question, labels) in picks where !labels.isEmpty {
            choices[question] = .array(labels.map(LinkJSON.string))
        }
        return ["id": .string(id), "choices": .object(choices)]
    }

    /// Vero se ogni domanda ha una scelta, e una sola dove non è multipla.
    public static func isComplete(_ item: PhoneInteractionItem, picks: [String: [String]]) -> Bool {
        guard item.answerable else { return false }
        return item.questions.allSatisfy { question in
            let chosen = picks[question.question] ?? []
            let labels = Set(question.options.map(\.label))
            guard !chosen.isEmpty, chosen.allSatisfy(labels.contains) else { return false }
            return question.multiSelect || chosen.count == 1
        }
    }
}

/// Le frasi della scheda «Computer».
public enum ComputerCopy {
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

    public static let noSession =
        "Il computer non risponde alla sessione dati: aggiorna BrainiacPlus sul computer, o riprova fra poco."
}
