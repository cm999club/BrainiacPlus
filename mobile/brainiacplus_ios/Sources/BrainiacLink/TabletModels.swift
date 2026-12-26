import Foundation

/// Un file di un modello, com'è su Hugging Face alla revisione fissata.
public struct TabletModelFile: Hashable, Sendable {
    public let name: String
    public let bytes: Int
    public let sha256: String
}

/// Un modello che gira dentro l'iPad, senza computer. L'elenco è chiuso:
/// revisione, pesi e impronte sono scritti qui, quindi si scarica solo
/// quello che è stato controllato.
public struct TabletModel: Hashable, Sendable, Identifiable {
    /// Anche il nome della cartella sul dispositivo.
    public let id: String
    public let title: String
    public let note: String
    /// Il repository su huggingface.co.
    public let repository: String
    public let revision: String
    public let files: [TabletModelFile]

    public var bytes: Int { files.reduce(0) { $0 + $1.bytes } }

    /// La memoria che serve per usarlo: i pesi, la conversazione
    /// (`contextTokens`, circa 1,2 GB) e un margine per l'app.
    public var memoryNeeded: Int { bytes + 1_600_000_000 }

    /// Quanta conversazione tiene a mente. Di più riempirebbe la memoria.
    public static let contextTokens = 8192

    public func url(of file: TabletModelFile) -> URL {
        URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(file.name)")!
    }

    /// Qwen3 di Alibaba (Apache 2.0), convertito per MLX dalla comunità.
    public static let all: [TabletModel] = [
        TabletModel(
            id: "qwen3-8b-4bit",
            title: "Qwen3 8B",
            note: "Il più capace. Per iPad con 16 GB di memoria.",
            repository: "mlx-community/Qwen3-8B-4bit",
            revision: "545dc4251c05440727734bcd94334791f6ab0192",
            files: [
                TabletModelFile(
                    name: "config.json", bytes: 939,
                    sha256: "e5485285fd7e289e76e9cffa112f6dc2e3426519082f7db9b69041589f81a218"),
                TabletModelFile(
                    name: "model.safetensors", bytes: 4_607_835_174,
                    sha256: "f2d29621aab300336ad645567ff38c42aac755513006ef4e8a579cf7ef5256d8"),
            ] + qwenWords
        ),
        TabletModel(
            id: "qwen3-4b-4bit",
            title: "Qwen3 4B",
            note: "Più leggero e più veloce. Per iPad con 8 GB di memoria.",
            repository: "mlx-community/Qwen3-4B-4bit",
            revision: "4dcb3d101c2a062e5c1d4bb173588c54ea6c4d25",
            files: [
                TabletModelFile(
                    name: "config.json", bytes: 937,
                    sha256: "b5efdcf3b0035a3638e7228dad4d85f5c4a23f156eb7cdb0b44c8366a5d34d9b"),
                TabletModelFile(
                    name: "model.safetensors", bytes: 2_263_022_529,
                    sha256: "e240c0bdc0ebb0681bf0da0f98d9719fd6ebe269a3633f81542c13e81345651d"),
            ] + qwenWords
        ),
    ]

    /// Il vocabolario, uguale in tutti i Qwen3 (`QwenTokenizer`).
    private static let qwenWords = [
        TabletModelFile(
            name: "added_tokens.json", bytes: 707,
            sha256: "c0284b582e14987fbd3d5a2cb2bd139084371ed9acbae488829a1c900833c680"),
        TabletModelFile(
            name: "merges.txt", bytes: 1_671_853,
            sha256: "8831e4f1a044471340f7c0a83d7bd71306a5b867e95fd870f74d0c5308a904d5"),
        TabletModelFile(
            name: "vocab.json", bytes: 2_776_833,
            sha256: "ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910"),
    ]
}

/// A che punto è un modello su questo dispositivo.
public enum TabletModelPhase: Equatable, Sendable {
    case absent
    /// Byte già arrivati.
    case downloading(Int)
    case checking
    case ready
    case failed(String)

    /// C'è del lavoro in corso.
    public var isBusy: Bool {
        switch self {
        case .downloading, .checking: return true
        case .absent, .ready, .failed: return false
        }
    }
}

/// Se un modello si può scaricare qui, adesso.
public enum TabletModelFit: Equatable, Sendable {
    case fits
    /// iPadOS non dà all'app abbastanza memoria.
    case memory(needed: Int, available: Int)
    /// Non c'è abbastanza spazio libero (margine compreso).
    case disk(needed: Int, free: Int)

    /// Lo spazio che resta libero dopo uno scaricamento, come sul computer.
    public static let diskMargin = 2_000_000_000

    /// [missing] sono i byte ancora da scaricare; [free] nil = non si sa, e
    /// allora decide il sistema.
    public static func of(_ model: TabletModel, missing: Int, memory: Int, free: Int?) -> TabletModelFit {
        if memory < model.memoryNeeded { return .memory(needed: model.memoryNeeded, available: memory) }
        if missing > 0, let free, free < missing + diskMargin {
            return .disk(needed: missing + diskMargin, free: free)
        }
        return .fits
    }
}

/// Le frasi della sezione «Su questo iPad».
public enum TabletCopy {
    public static let title = "Su questo iPad"
    public static let intro =
        "Un modello che gira dentro l'iPad: risponde anche senza computer e senza rete, e quello che scrivi non esce di qui."
    public static let trial =
        "È una prova. Nella chat conversa e basta; in un progetto dell'iPad legge e scrive i suoi file. Non vede il computer né internet, e può sbagliare."
    public static let download =
        "Si scarica da Hugging Face una volta sola, solo in Wi-Fi, e continua anche se esci dall'app."
    public static let checking = "Controllo che sia arrivato intero…"
    public static let opening = "Carico il modello in memoria…"
    public static let empty = "Scrivi qui sotto. Risponde il modello dentro l'iPad."
    public static let emptyWork = "Chiedi una cosa sui file di questo progetto: li legge e li scrive qui, sull'iPad."
    public static let projects =
        "Vivono dentro l'iPad: ci lavori anche senza computer e senza rete. Li trovi pure nell'app File."
    public static let placeholder = "Scrivi al modello dell'iPad"
    public static let deleted = "Lo potrai scaricare di nuovo quando vuoi."
    public static let tooLong = "Girava in tondo e l'ho fermato. Chiedi una cosa più piccola."
    public static let notHere = "Qui il modello non gira: serve un iPad vero."

    public static func size(_ model: TabletModel) -> String { ModelsCopy.size(model.bytes) }

    public static func progress(_ received: Int, of model: TabletModel) -> String {
        "\(ModelsCopy.size(received)) di \(ModelsCopy.size(model.bytes))"
    }

    /// Il motivo per cui non si può, o nil se si può.
    public static func obstacle(_ fit: TabletModelFit) -> String? {
        switch fit {
        case .fits:
            return nil
        case .memory(let needed, let available):
            return "Vuole \(ModelsCopy.size(needed)) di memoria e iPadOS ne lascia all'app \(ModelsCopy.size(available))."
        case .disk(let needed, let free):
            return "Servono \(ModelsCopy.size(needed)) liberi e ce ne sono \(ModelsCopy.size(free))."
        }
    }

    /// «18,4 parole al secondo» sarebbe inventato: il motore conta token.
    public static func speed(_ tokensPerSecond: Double) -> String? {
        guard tokensPerSecond.isFinite, tokensPerSecond > 0 else { return nil }
        let tenths = Int((tokensPerSecond * 10).rounded())
        return "\(tenths / 10),\(tenths % 10) token al secondo"
    }

    /// Cosa sa di sé il modello: poche righe, perché le rilegge ogni volta.
    public static let instructions = """
        Sei BrainiacPlus, un assistente che gira dentro l'iPad della persona, senza rete. \
        Rispondi nella lingua in cui ti scrive, in modo chiaro e diretto. \
        Non hai strumenti: non puoi leggere file, usare il computer, cercare su internet né sapere \
        la data di oggi. Se serve una di queste cose dillo, invece di inventare.
        """

    /// Come [instructions], per un progetto che sta nell'iPad.
    public static func instructions(project name: String) -> String {
        """
        Sei BrainiacPlus, un assistente che gira dentro l'iPad della persona, senza rete. \
        Rispondi nella lingua in cui ti scrive, in modo chiaro e diretto. \
        Lavorate al progetto «\(name)», una cartella di file. Per vedere o cambiare i file usa le \
        funzioni qui sotto: non dire di averlo fatto se non le hai usate. Leggi un file prima di \
        cambiarlo. Quando hai finito, dì in una frase cosa hai fatto. \
        Non puoi usare internet, il computer o altri programmi, e non sai la data di oggi.

        \(TabletCommand.prompt)
        """
    }
}
