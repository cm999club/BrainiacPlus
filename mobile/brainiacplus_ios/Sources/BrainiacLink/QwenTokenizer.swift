import Foundation

/// Il tokenizer dei modelli Qwen3 (BPE sui byte), scritto qui: il motore MLX
/// non ne ha uno suo, e questo evita di portare altri pacchetti nell'app.
/// Legge i file del modello (`vocab.json`, `merges.txt`,
/// `added_tokens.json`) e dà gli stessi numeri della libreria originale
/// (confronto in `QwenTokenizerTests`).
public struct QwenTokenizer: Sendable {
    /// Un messaggio della conversazione, col ruolo di ChatML
    /// (`system`, `user`, `assistant`).
    public struct Turn: Equatable, Sendable {
        public let role: String
        public let content: String

        public init(role: String, content: String) {
            self.role = role
            self.content = content
        }
    }

    public enum Failure: Error, Equatable {
        /// Un file del modello non è come ci si aspetta.
        case unreadable(String)
    }

    private struct Merge {
        let rank: Int
        let id: Int
    }

    private let ids: [String: Int]
    private let tokens: [String?]
    private let bytes: [[UInt8]]
    /// I token per i singoli byte, all'indice del byte.
    private let byteIds: [Int]
    private let merges: [UInt64: Merge]
    private let controls: Set<Int>
    private let splitter: NSRegularExpression

    /// Come Qwen divide il testo prima di unire i byte.
    private static let pattern =
        #"(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?\p{L}+|\p{N}| ?[^\s\p{L}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+"#

    public init(directory: URL) throws {
        func read(_ name: String) throws -> Data {
            guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else {
                throw Failure.unreadable(name)
            }
            return data
        }
        try self.init(
            vocabulary: read("vocab.json"), merges: read("merges.txt"), added: read("added_tokens.json"))
    }

    public init(vocabulary: Data, merges mergesFile: Data, added: Data) throws {
        guard let vocab = try? JSONDecoder().decode([String: Int].self, from: vocabulary) else {
            throw Failure.unreadable("vocab.json")
        }
        guard let extra = try? JSONDecoder().decode([String: Int].self, from: added) else {
            throw Failure.unreadable("added_tokens.json")
        }
        let known = vocab.merging(extra) { _, new in new }
        // Un numero fuori misura non deve far crescere la tabella.
        guard let top = known.values.max(), known.values.allSatisfy({ $0 >= 0 }), top < 1_000_000 else {
            throw Failure.unreadable("vocab.json")
        }

        let alphabet = Self.byteAlphabet
        var byteOf: [Unicode.Scalar: UInt8] = [:]
        for (byte, scalar) in alphabet.enumerated() { byteOf[scalar] = UInt8(byte) }

        var tokens = [String?](repeating: nil, count: top + 1)
        var bytes = [[UInt8]](repeating: [], count: top + 1)
        for (token, id) in vocab {
            tokens[id] = token
            bytes[id] = token.unicodeScalars.compactMap { byteOf[$0] }
        }
        for (token, id) in extra {
            tokens[id] = token
            bytes[id] = Array(token.utf8)
        }

        let byteIds = alphabet.map { vocab[String($0)] }
        guard !byteIds.contains(where: { $0 == nil }) else { throw Failure.unreadable("vocab.json") }

        var table: [UInt64: Merge] = [:]
        // La prima riga è la versione del file.
        for (rank, line) in mergesFile.split(separator: 0x0A).dropFirst().enumerated() {
            let parts = line.split(separator: 0x20)
            guard parts.count == 2 else { throw Failure.unreadable("merges.txt") }
            let left = String(decoding: parts[0], as: UTF8.self)
            let right = String(decoding: parts[1], as: UTF8.self)
            guard let a = vocab[left], let b = vocab[right], let id = vocab[left + right] else {
                throw Failure.unreadable("merges.txt")
            }
            table[Self.key(a, b)] = Merge(rank: rank, id: id)
        }

        self.ids = known
        self.tokens = tokens
        self.bytes = bytes
        self.byteIds = byteIds.compactMap { $0 }
        self.merges = table
        // Quelli che reggono la conversazione; `<think>` e simili sono testo.
        self.controls = Set(extra.filter { $0.key.hasPrefix("<|") && $0.key.hasSuffix("|>") }.values)
        self.splitter = try NSRegularExpression(pattern: Self.pattern)
    }

    // MARK: - Testo

    /// I token di un testo. Un `<|im_end|>` scritto nel testo resta testo:
    /// chi scrive non può chiudere il suo messaggio e fingersi un altro.
    public func encode(_ text: String) -> [Int] {
        let normal = text.precomposedStringWithCanonicalMapping
        let source = normal as NSString
        var out: [Int] = []
        for match in splitter.matches(in: normal, range: NSRange(location: 0, length: source.length)) {
            join(Array(source.substring(with: match.range).utf8), into: &out)
        }
        return out
    }

    public func decode(_ ids: [Int], skipControls: Bool = false) -> String {
        var out: [UInt8] = []
        for id in ids where bytes.indices.contains(id) {
            if skipControls && controls.contains(id) { continue }
            out.append(contentsOf: bytes[id])
        }
        return String(decoding: out, as: UTF8.self)
    }

    public func id(of token: String) -> Int? { ids[token] }

    public func token(_ id: Int) -> String? {
        tokens.indices.contains(id) ? tokens[id] : nil
    }

    // MARK: - Conversazione

    /// La conversazione come la vuole Qwen3 (ChatML), pronta per la risposta
    /// successiva e col ragionamento spento: su un tablet la risposta deve
    /// arrivare subito.
    public func encode(chat turns: [Turn]) throws -> [Int] {
        guard let start = ids["<|im_start|>"], let end = ids["<|im_end|>"],
              let think = ids["<think>"], let thought = ids["</think>"]
        else { throw Failure.unreadable("added_tokens.json") }
        let newline = encode("\n")
        let blank = encode("\n\n")
        var out: [Int] = []
        for turn in turns {
            out.append(start)
            out += encode("\(turn.role)\n\(turn.content)")
            out.append(end)
            out += newline
        }
        out.append(start)
        out += encode("assistant\n")
        out.append(think)
        out += blank
        out.append(thought)
        out += blank
        return out
    }

    // MARK: - BPE

    private static func key(_ a: Int, _ b: Int) -> UInt64 { UInt64(a) << 32 | UInt64(b) }

    /// Unisce le coppie vicine, sempre quella col rango più basso prima.
    private func join(_ piece: [UInt8], into out: inout [Int]) {
        var parts = piece.map { byteIds[Int($0)] }
        // next[i] = l'unione di parts[i] con parts[i + 1], se esiste.
        var next = parts.indices.map { merge(parts, $0) }
        while true {
            var best = -1
            var rank = Int.max
            for (index, candidate) in next.enumerated() {
                if let candidate, candidate.rank < rank {
                    best = index
                    rank = candidate.rank
                }
            }
            guard best >= 0, let merged = next[best] else { break }
            parts[best] = merged.id
            parts.remove(at: best + 1)
            next.remove(at: best + 1)
            next[best] = merge(parts, best)
            if best > 0 { next[best - 1] = merge(parts, best - 1) }
        }
        out += parts
    }

    private func merge(_ parts: [Int], _ index: Int) -> Merge? {
        index + 1 < parts.count ? merges[Self.key(parts[index], parts[index + 1])] : nil
    }

    /// Il carattere che sta per ogni byte nei file del vocabolario: quelli
    /// stampabili per sé, gli altri da U+0100 in poi.
    private static let byteAlphabet: [Unicode.Scalar] = {
        var spare: UInt32 = 256
        return (0..<256).map { byte in
            switch byte {
            case 0x21...0x7E, 0xA1...0xAC, 0xAE...0xFF:
                return Unicode.Scalar(UInt8(byte))
            default:
                defer { spare += 1 }
                return Unicode.Scalar(spare) ?? " "
            }
        }
    }()
}
