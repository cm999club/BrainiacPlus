import Foundation

// Il Markdown che i modelli scrivono davvero, letto a blocchi: titoli,
// elenchi, codice, tabelle, citazioni e, dentro una riga, grassetto,
// corsivo, `codice` e link. È lo stesso lettore del computer e di Android
// (`widgets/chat/markdown_blocks.dart`), con la stessa promessa: quello che
// non si capisce resta testo, non si perde un carattere della risposta.
// Solo Foundation, così si prova con `swift test` su Linux.

/// Un blocco di una risposta.
public enum MarkdownBlock: Equatable, Sendable {
    case paragraph(String)
    /// Livello da 1 a 3.
    case heading(Int, String)
    /// `marker` nil per un pallino, «3.» per una voce numerata; `checked`
    /// per le caselle `- [x]`.
    case item(marker: String?, depth: Int, checked: Bool?, String)
    case code(language: String?, String)
    /// `callout`: note, tip, important, warning, caution; nil per una
    /// citazione semplice.
    case quote(callout: String?, String)
    case rule
    /// Le righe della tabella, l'intestazione per prima.
    case table([[String]])

    public static func parse(_ source: String) -> [MarkdownBlock] {
        var reader = BlockReader(source)
        return reader.read()
    }
}

/// Un pezzo di riga col suo stile.
public struct MarkdownSpan: Equatable, Sendable {
    public enum Style: Equatable, Sendable {
        case plain, bold, italic, code, strike
        case link(String)
    }

    public let text: String
    public let style: Style

    public init(_ text: String, _ style: Style = .plain) {
        self.text = text
        self.style = style
    }

    private static let inline = Pattern(
        #"(`[^`\n]+`)|(\*\*[^*\n]+\*\*)|(__[^_\n]+__)|(\[[^\]\n]+\]\([^)\s]+\))"#
            + #"|(\*[^*\s][^*\n]*\*)|(~~[^~\n]+~~)|(https?://[^\s<>()\[\]`]+)"#)
    /// La punteggiatura che chiude una frase non fa parte dell'indirizzo.
    private static let urlTail = Pattern(#"[.,;:!?»"']+$"#)

    public static func parse(_ text: String) -> [MarkdownSpan] {
        var spans: [MarkdownSpan] = []
        var last = text.startIndex
        for match in inline.matches(text) {
            if match.range.lowerBound > last {
                spans.append(MarkdownSpan(String(text[last..<match.range.lowerBound])))
            }
            let token = String(text[match.range])
            switch match.groups.firstIndex(where: { $0 != nil }) {
            case 0: spans.append(MarkdownSpan(token.trimmed(1), .code))
            case 1, 2: spans.append(MarkdownSpan(token.trimmed(2), .bold))
            case 3:
                let parts = token.trimmed(1).components(separatedBy: "](")
                spans.append(MarkdownSpan(parts[0], .link(parts.dropFirst().joined(separator: "]("))))
            case 5: spans.append(MarkdownSpan(token.trimmed(2), .strike))
            case 6:
                let tail = urlTail.first(token)?.range.lowerBound ?? token.endIndex
                let url = String(token[..<tail])
                spans.append(MarkdownSpan(url, .link(url)))
                if tail < token.endIndex { spans.append(MarkdownSpan(String(token[tail...]))) }
            default: spans.append(MarkdownSpan(token.trimmed(1), .italic))
            }
            last = match.range.upperBound
        }
        if last < text.endIndex { spans.append(MarkdownSpan(String(text[last...]))) }
        return spans
    }

    /// L'indirizzo che un tocco può aprire: solo il web. Una risposta non
    /// deve poter lanciare altro.
    public var webLink: URL? {
        guard case .link(let address) = style, let url = URL(string: address),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        else { return nil }
        return url
    }
}

private struct BlockReader {
    private static let heading = Pattern(#"^(#{1,6})\s+(.*)$"#)
    private static let bullet = Pattern(#"^([ \t]*)[-*+]\s+(.*)$"#)
    private static let numbered = Pattern(#"^([ \t]*)(\d+)[.)]\s+(.*)$"#)
    private static let task = Pattern(#"^\[([ xX])\]\s+(.*)$"#)
    private static let callout = Pattern(#"^\[!([A-Za-z]+)\]\s*(.*)$"#)
    private static let callouts: Set = ["note", "tip", "important", "warning", "caution"]
    // Tre accenti o più: un recinto più lungo può contenere ```, e lo chiude
    // solo uno lungo almeno quanto lui.
    private static let fence = Pattern(#"^\s*(`{3,})\s*([\w+-]*)\s*$"#)
    private static let rule = Pattern(#"^\s*(-{3,}|\*{3,}|_{3,})\s*$"#)
    private static let tableRule = Pattern(#"^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$"#)

    private let lines: [String]
    private var at = 0
    private var blocks: [MarkdownBlock] = []
    private var paragraph: [String] = []

    init(_ source: String) {
        lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    }

    mutating func read() -> [MarkdownBlock] {
        while at < lines.count { step(lines[at]) }
        flush()
        return blocks
    }

    private mutating func flush() {
        guard !paragraph.isEmpty else { return }
        blocks.append(.paragraph(paragraph.joined(separator: "\n")))
        paragraph = []
    }

    private mutating func add(_ block: MarkdownBlock) {
        flush()
        blocks.append(block)
    }

    private mutating func step(_ line: String) {
        if let open = Self.fence.first(line)?.groups {
            readCode(ticks: open[0]?.count ?? 3, language: open[1] ?? "")
            return
        }
        if line.isBlank {
            flush()
            at += 1
            return
        }
        if continuesItem(line) { return }
        // La tabella va provata prima della linea: «|---|---|» ha i trattini.
        if line.contains("|"), at + 1 < lines.count,
           lines[at + 1].contains("|"), Self.tableRule.first(lines[at + 1]) != nil {
            readTable(line)
            return
        }
        if line.trimmingCharacters(in: .whitespaces).hasPrefix(">") {
            readQuote()
            return
        }
        at += 1
        if Self.rule.first(line) != nil {
            add(.rule)
        } else if let h = Self.heading.first(line)?.groups {
            let text = (h[1] ?? "").trimmingCharacters(in: .whitespaces)
            add(.heading(min(3, h[0]?.count ?? 1), text))
        } else if let b = Self.bullet.first(line)?.groups {
            let box = Self.task.first(b[1] ?? "")?.groups
            add(.item(
                marker: nil, depth: Self.depth(b[0] ?? ""),
                checked: box.map { $0[0] != " " }, box?[1] ?? b[1] ?? ""))
        } else if let n = Self.numbered.first(line)?.groups {
            add(.item(marker: "\(n[1] ?? "1").", depth: Self.depth(n[0] ?? ""), checked: nil, n[2] ?? ""))
        } else {
            paragraph.append(line)
        }
    }

    /// Due spazi (o un tab) per livello, al più quattro livelli.
    private static func depth(_ indent: String) -> Int {
        min(4, indent.replacingOccurrences(of: "\t", with: "    ").count / 2)
    }

    /// Un recinto non chiuso (la risposta sta ancora arrivando) arriva in
    /// fondo: il codice si vede come codice mentre cresce.
    private mutating func readCode(ticks: Int, language: String) {
        at += 1
        var code: [String] = []
        while at < lines.count {
            let end = lines[at].trimmingCharacters(in: .whitespaces)
            if end.count >= ticks, end.allSatisfy({ $0 == "`" }) { break }
            code.append(lines[at])
            at += 1
        }
        at += 1
        add(.code(language: language.isEmpty ? nil : language, code.joined(separator: "\n")))
    }

    /// Una riga rientrata subito sotto una voce d'elenco ne è il seguito.
    private mutating func continuesItem(_ line: String) -> Bool {
        guard paragraph.isEmpty, at > 0, !lines[at - 1].isBlank,
              case .item(let marker, let depth, let checked, let text)? = blocks.last,
              line.prefix(while: { $0 == " " || $0 == "\t" }).count >= 2,
              Self.bullet.first(line) == nil, Self.numbered.first(line) == nil
        else { return false }
        let more = line.trimmingCharacters(in: .whitespaces)
        blocks[blocks.count - 1] = .item(marker: marker, depth: depth, checked: checked, text + "\n" + more)
        at += 1
        return true
    }

    private mutating func readTable(_ head: String) {
        var rows = [Self.cells(head)]
        at += 2
        while at < lines.count, !lines[at].isBlank, lines[at].contains("|") {
            rows.append(Self.cells(lines[at]))
            at += 1
        }
        add(.table(rows))
    }

    private static func cells(_ line: String) -> [String] {
        var text = Substring(line.trimmingCharacters(in: .whitespaces))
        if text.hasPrefix("|") { text = text.dropFirst() }
        if text.hasSuffix("|") { text = text.dropLast() }
        return text.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private mutating func readQuote() {
        var quoted: [String] = []
        while at < lines.count {
            let line = lines[at].trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(">") else { break }
            let text = line.dropFirst()
            quoted.append(String(text.hasPrefix(" ") ? text.dropFirst() : text))
            at += 1
        }
        var kind: String?
        if let head = quoted.first.flatMap(Self.callout.first)?.groups,
           let named = head[0]?.lowercased(), Self.callouts.contains(named) {
            kind = named
            let rest = (head[1] ?? "").trimmingCharacters(in: .whitespaces)
            if rest.isEmpty { quoted.removeFirst() } else { quoted[0] = rest }
        }
        add(.quote(callout: kind, quoted.joined(separator: "\n")))
    }
}

/// Una parte di una risposta: testo, o un artefatto (una pagina, un
/// documento, del codice che il modello consegna a parte).
public enum ReplyPart: Equatable, Sendable {
    case text(String)
    case artifact(ChatArtifact)

    private static let open = Pattern(#"<artifact\b([^>]*)>"#, ignoresCase: true)
    private static let close = Pattern(#"</artifact\s*>"#, ignoresCase: true)
    private static let fence = Pattern(#"^[ \t]*`{3,}[^\n]*$"#, multiline: true)

    /// La risposta divisa, nell'ordine in cui il modello l'ha scritta.
    public static func split(_ reply: String) -> [ReplyPart] {
        guard reply.range(of: "<artifact", options: .caseInsensitive) != nil else { return [.text(reply)] }
        var parts: [ReplyPart] = []
        var cursor = reply.startIndex
        var search = cursor
        func addText(_ text: Substring) {
            if !String(text).isBlank { parts.append(.text(String(text))) }
        }
        while let tag = open.first(reply, from: search) {
            // Dentro un blocco ``` un tag è codice d'esempio.
            let before = String(reply[cursor..<tag.range.lowerBound])
            guard fence.matches(before).count.isMultiple(of: 2) else {
                search = tag.range.upperBound
                continue
            }
            addText(reply[cursor..<tag.range.lowerBound])
            let end = close.first(reply, from: tag.range.upperBound)
            let body = reply[tag.range.upperBound..<(end?.range.lowerBound ?? reply.endIndex)]
            parts.append(.artifact(ChatArtifact(
                attributes: tag.groups[0] ?? "", body: String(body), isComplete: end != nil)))
            cursor = end?.range.upperBound ?? reply.endIndex
            search = cursor
        }
        addText(reply[cursor...])
        return parts.isEmpty ? [.text(reply)] : parts
    }
}

/// Un `<artifact title type>` scritto in una risposta.
public struct ChatArtifact: Equatable, Sendable {
    public let title: String
    /// Com'è scritto: markdown, html, code, svg…
    public let type: String
    public let language: String?
    public let content: String
    /// Falso mentre il modello lo sta ancora scrivendo.
    public let isComplete: Bool

    private static let attribute = Pattern(#"([A-Za-z_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#)

    init(attributes: String, body: String, isComplete: Bool) {
        var named: [String: String] = [:]
        for match in Self.attribute.matches(attributes) {
            named[(match.groups[0] ?? "").lowercased()] = match.groups[1] ?? match.groups[2] ?? match.groups[3]
        }
        let title = (named["title"] ?? "").trimmingCharacters(in: .whitespaces)
        self.title = title.isEmpty ? "Senza titolo" : title
        type = (named["type"] ?? "").lowercased()
        language = named["language"] ?? named["lang"]
        content = body.trimmingCharacters(in: .newlines)
        self.isComplete = isComplete
    }

    /// Un documento si legge formattato; il resto (codice, HTML, SVG) si
    /// legge com'è scritto.
    public var isDocument: Bool {
        type.contains("markdown") || type.contains("document") || type == "text/md"
            || (type.isEmpty && language == nil)
    }

    public var kind: String {
        if isDocument { return "Documento" }
        if type.contains("html") { return "Pagina web" }
        if type.contains("svg") { return "Disegno" }
        return "Codice"
    }
}

/// Un'espressione regolare già compilata. `Sendable` perché
/// `NSRegularExpression` non cambia dopo la nascita.
struct Pattern: @unchecked Sendable {
    struct Match {
        let range: Range<String.Index>
        /// I gruppi, dal primo; nil per quelli che non hanno preso niente.
        let groups: [String?]
    }

    private let regex: NSRegularExpression

    /// Il modello è scritto nel codice: se non si compila è un errore nostro.
    init(_ pattern: String, multiline: Bool = false, ignoresCase: Bool = false) {
        var options: NSRegularExpression.Options = []
        if multiline { options.insert(.anchorsMatchLines) }
        if ignoresCase { options.insert(.caseInsensitive) }
        // swiftlint:disable:next force_try
        regex = try! NSRegularExpression(pattern: pattern, options: options)
    }

    func matches(_ text: String) -> [Match] {
        regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { read($0, text) }
    }

    func first(_ text: String) -> Match? { first(text, from: text.startIndex) }

    func first(_ text: String, from: String.Index) -> Match? {
        regex.firstMatch(in: text, range: NSRange(from..., in: text)).flatMap { read($0, text) }
    }

    private func read(_ result: NSTextCheckingResult, _ text: String) -> Match? {
        guard let range = Range(result.range, in: text) else { return nil }
        let groups = (1..<max(1, result.numberOfRanges)).map { index in
            Range(result.range(at: index), in: text).map { String(text[$0]) }
        }
        return Match(range: range, groups: groups)
    }
}

extension String {
    var isBlank: Bool { allSatisfy(\.isWhitespace) }

    /// Senza i primi e gli ultimi [count] caratteri.
    func trimmed(_ count: Int) -> String { String(dropFirst(count).dropLast(count)) }
}
