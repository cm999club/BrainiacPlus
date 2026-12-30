import Foundation

// I box sotto una risposta dell'agente: gli impegni, la posta, le chat di
// WhatsApp, le righe di un database. Il computer li ha già letti dalle
// risposte dei suoi strumenti (`phone_api/phone_boxes.dart`); qui si
// controllano e si mettono in parole. La forma è la fixture
// `session_chat_boxes`, che leggono anche i test Dart.

/// Un momento com'è scritto, senza fuso: «2026-12-28» o «2026-12-28T11:00».
public struct BoxMoment: Equatable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int
    /// Nil se è un giorno intero.
    public let clock: String?

    private static let shape = Pattern(#"^(\d{4})-(\d\d)-(\d\d)(?:T(\d\d:\d\d))?$"#)

    public init?(_ text: String?) {
        guard let text, let match = Self.shape.first(text),
              let year = match.groups[0].flatMap({ Int($0) }),
              let month = match.groups[1].flatMap({ Int($0) }),
              let day = match.groups[2].flatMap({ Int($0) })
        else { return nil }
        self.year = year
        self.month = month
        self.day = day
        clock = match.groups[3]
    }

    public func isSameDay(as other: BoxMoment) -> Bool {
        (year, month, day) == (other.year, other.month, other.day)
    }
}

/// Un indirizzo che un tocco apre, col suo perché: `meet`, `directions`, `fill`.
public struct BoxAction: Equatable, Sendable {
    public let kind: String
    public let link: URL

    static func parse(_ raw: LinkJSON?) -> BoxAction? {
        guard let kind = raw?["kind"]?.string, let link = ChatBox.link(raw?["link"]) else { return nil }
        return BoxAction(kind: kind, link: link)
    }
}

/// Una riga di un box.
public struct BoxRow: Equatable, Sendable {
    public let title: String?
    public let detail: String?
    public let note: String?
    public let at: BoxMoment?
    public let until: BoxMoment?
    /// Il segno davanti: `person`, un numero, il tipo di un file, cosa fa una
    /// modifica.
    public let mark: String?
    public let link: URL?
    public let action: BoxAction?
    /// I fatti piccoli: `place`, `guests`, `size`… col loro valore.
    public let facts: [String: String]
    public let flags: Set<String>

    static func parse(_ raw: LinkJSON) -> BoxRow {
        var facts: [String: String] = [:]
        for fact in raw["facts"]?.array ?? [] {
            if let kind = fact["kind"]?.string { facts[kind] = fact["value"]?.string }
        }
        return BoxRow(
            title: raw["title"]?.string, detail: raw["detail"]?.string, note: raw["note"]?.string,
            at: BoxMoment(raw["at"]?.string), until: BoxMoment(raw["until"]?.string),
            mark: raw["mark"]?.string, link: ChatBox.link(raw["link"]),
            action: BoxAction.parse(raw["action"]), facts: facts, flags: ChatBox.flags(raw))
    }
}

/// Le righe e le colonne di una tabella.
public struct BoxTable: Equatable, Sendable {
    public let columns: [String]
    public let rows: [[String]]
    /// Le colonne di numeri, che si allineano a destra.
    public let numeric: Set<Int>

    static func parse(_ raw: LinkJSON?) -> BoxTable? {
        guard let columns = raw?["columns"]?.array?.map({ $0.string ?? "" }), !columns.isEmpty else { return nil }
        return BoxTable(
            columns: columns,
            rows: (raw?["rows"]?.array ?? []).map { ($0.array ?? []).map { $0.string ?? "" } },
            numeric: Set((raw?["numeric"]?.array ?? []).compactMap(\.int)))
    }

    /// Due colonne, la seconda di numeri: si leggono meglio come barre. Le
    /// parti da 0 a 1, o nil se una cella non è un numero.
    public var bars: [Double]? {
        guard columns.count == 2, numeric == [1], rows.count > 1 else { return nil }
        let values = rows.map { $0.count > 1 ? Double($0[1]) : nil }
        let numbers = values.compactMap { $0 }
        guard numbers.count == rows.count, numbers.allSatisfy({ $0 >= 0 }), let top = numbers.max(), top > 0
        else { return nil }
        return numbers.map { $0 / top }
    }
}

public struct ChatBox: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable {
        case events, busy, mails, mail, files, document, answers, table, tables, slides, form, tasks,
             people, done, places, route, weather, code, results, chats, conversation, message,
             migration, web, github
    }

    /// La stessa richiesta rifatta ha la stessa chiave.
    public let id: String
    public let kind: Kind
    /// Il servizio: «Google Calendar», «WhatsApp», il nome di un server.
    public let source: String
    /// Il segno: un file di Google, o `whatsapp`, `instagram`, `supabase`,
    /// `database`, `github`, `web`.
    public let icon: String
    public let title: String?
    public let count: Int
    public let change: String?
    public let text: String?
    public let error: String?
    public let at: BoxMoment?
    public let link: URL?
    public let action: BoxAction?
    /// Ce n'è ancora: qui c'è una parte.
    public let hasMore: Bool
    public let flags: Set<String>
    public let rows: [BoxRow]
    public let table: BoxTable?

    /// Un tipo che questa versione non conosce non si disegna: nil.
    public static func parse(_ raw: LinkJSON) -> ChatBox? {
        guard let key = raw["key"]?.string, let kind = raw["kind"]?.string.flatMap(Kind.init) else { return nil }
        let rows = (raw["rows"]?.array ?? []).map(BoxRow.parse)
        return ChatBox(
            id: key, kind: kind, source: raw["source"]?.string ?? "", icon: raw["icon"]?.string ?? "",
            title: raw["title"]?.string, count: raw["count"]?.int ?? rows.count,
            change: raw["change"]?.string, text: raw["text"]?.string, error: raw["error"]?.string,
            at: BoxMoment(raw["at"]?.string), link: link(raw["link"]), action: BoxAction.parse(raw["action"]),
            hasMore: raw["more"]?.bool == true, flags: flags(raw), rows: rows,
            table: BoxTable.parse(raw["table"]))
    }

    /// Un box apre solo pagine del web, con un sito vero e senza nome e
    /// password dentro.
    static func link(_ raw: LinkJSON?) -> URL? {
        guard let text = raw?.string, let url = URL(string: text),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.contains(".") == true, url.user == nil
        else { return nil }
        return url
    }

    static func flags(_ raw: LinkJSON) -> Set<String> {
        Set((raw["flags"]?.array ?? []).compactMap(\.string))
    }
}

/// Le parole dei box, le stesse del computer in italiano.
public enum BoxCopy {
    public static let more = "Non è tutto: qui c'è solo una parte."
    public static let openTable = "Apri la tabella intera"
    public static let fill = "Apri il modulo"
    public static let losesData = "Cancella dei dati: leggila bene prima di applicarla."
    public static let applyOnComputer =
        "Il database non è ancora cambiato: la provi e la applichi sul computer, in Database → Modifiche."
    public static let draftWhere = "Non è partito niente: la invii dalla pagina WhatsApp del computer."
    public static let captionLost = "Instagram l'ha pubblicato senza il testo: aggiungilo da lì."

    public static func showMore(_ count: Int) -> String { "Mostra altri \(count)" }
    public static let showLess = "Mostra meno"

    public static func name(_ box: ChatBox) -> String {
        switch box.kind {
        case .web: return "Ricerca sul web"
        case .migration: return "Supabase · Database"
        default: return box.source
        }
    }

    public static func headline(_ box: ChatBox) -> String {
        let title = box.title ?? ""
        switch box.kind {
        case .events: return counted(box.count, "1 impegno", "impegni")
        case .busy: return "Disponibilità"
        case .mails: return title.isEmpty ? counted(box.count, "1 email", "email") : title
        case .mail: return title.isEmpty ? "Senza oggetto" : title
        case .files: return counted(box.count, "1 file", "file")
        case .answers: return title.isEmpty ? counted(box.count, "1 risposta", "risposte") : title
        case .table: return title.isEmpty ? counted(box.count, "1 riga", "righe") : title
        case .tables: return counted(box.count, "1 tabella", "tabelle")
        case .tasks: return box.count == 0 ? "Tutto fatto" : counted(box.count, "1 cosa da fare", "cose da fare")
        case .people: return counted(box.count, "1 contatto", "contatti")
        case .places: return counted(box.count, "1 luogo", "luoghi")
        case .results:
            return box.icon == "instagram"
                ? "Ultimi post di \(title)" : counted(box.count, "1 risultato", "risultati")
        case .chats: return counted(box.count, "1 chat", "chat")
        case .done: return changes[box.change ?? ""] ?? "Fatto"
        case .route: return title.isEmpty ? "Percorso" : "Verso \(title)"
        case .weather: return title.isEmpty ? "Meteo" : title
        case .code: return box.error == nil ? "Codice eseguito" : "Il codice si è fermato su un errore"
        case .message:
            switch box.change {
            case "scheduled": return "Messaggio programmato per \(title)"
            case "draft": return "Bozza per \(title)"
            default: return "Messaggio inviato a \(title)"
            }
        case .github: return box.change == "published" ? "Pubblicato: \(title)" : "Commit inviati a \(title)"
        case .document, .slides, .form, .conversation, .migration, .web:
            return title.isEmpty ? "Senza titolo" : title
        }
    }

    private static let changes = [
        "created": "Creazione riuscita", "changed": "Modifica salvata", "deleted": "Eliminazione riuscita",
        "sent": "Messaggio inviato", "draft": "Bozza salvata", "shared": "Condivisione aggiornata",
        "copied": "Copia creata", "saved": "File salvato", "started": "Macchina accesa",
        "stopped": "Macchina spenta", "published": "È su Instagram",
    ]

    /// Se il titolo dice com'è andata: vero bene, falso male, nil niente.
    public static func outcome(_ box: ChatBox) -> Bool? {
        switch box.kind {
        case .done, .github: return true
        case .message: return box.change == "draft" ? nil : true
        case .code: return box.error == nil
        default: return nil
        }
    }

    public static func action(_ action: BoxAction) -> String {
        switch action.kind {
        case "meet": return "Entra in Meet"
        case "fill": return fill
        case "directions": return "Indicazioni"
        default: return "Apri"
        }
    }

    public static func counted(_ count: Int, _ one: String, _ many: String) -> String {
        count == 1 ? one : "\(count) \(many)"
    }

    // MARK: - Date

    private static let days = ["dom", "lun", "mar", "mer", "gio", "ven", "sab"]
    private static let months = [
        "gen", "feb", "mar", "apr", "mag", "giu", "lug", "ago", "set", "ott", "nov", "dic",
    ]

    public static func month(_ at: BoxMoment) -> String { months[min(max(at.month, 1), 12) - 1] }

    private static func date(_ at: BoxMoment, _ calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(year: at.year, month: at.month, day: at.day, hour: 12))
    }

    /// «Domani», «lun».
    public static func weekday(
        _ at: BoxMoment, now: Date = Date(), calendar: Calendar = .current
    ) -> String {
        guard let day = date(at, calendar) else { return "" }
        let from = calendar.startOfDay(for: now)
        switch calendar.dateComponents([.day], from: from, to: calendar.startOfDay(for: day)).day {
        case -1: return "Ieri"
        case 0: return "Oggi"
        case 1: return "Domani"
        default: return days[calendar.component(.weekday, from: day) - 1]
        }
    }

    /// «Oggi», «mer 30 dic», «ven 1 gen 2027» se è di un altro anno.
    public static func day(_ at: BoxMoment, now: Date = Date(), calendar: Calendar = .current) -> String {
        let name = weekday(at, now: now, calendar: calendar)
        if ["Ieri", "Oggi", "Domani"].contains(name) { return name }
        let year = at.year == calendar.component(.year, from: now) ? "" : " \(at.year)"
        return "\(name) \(at.day) \(month(at))\(year)"
    }

    /// L'ora se è di oggi, se no il giorno: come in un elenco di messaggi.
    public static func recent(_ at: BoxMoment, now: Date = Date(), calendar: Calendar = .current) -> String {
        let day = day(at, now: now, calendar: calendar)
        return day == "Oggi" ? at.clock ?? day : day
    }

    /// Le ore di un impegno, il cui giorno si legge già accanto.
    public static func hours(_ row: BoxRow, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let at = row.at else { return nil }
        guard let until = row.until, !until.isSameDay(as: at) else {
            guard let from = at.clock else { return "Tutto il giorno" }
            return row.until?.clock.map { "\(from) – \($0)" } ?? from
        }
        let said = { (moment: BoxMoment) in
            [day(moment, now: now, calendar: calendar), moment.clock].compactMap { $0 }.joined(separator: " ")
        }
        return "\(said(at)) – \(said(until))"
    }

    /// Giorno e ore insieme: «Domani, 11:00 – 12:30».
    public static func moment(_ row: BoxRow, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let at = row.at, let hours = hours(row, now: now, calendar: calendar) else { return nil }
        if let until = row.until, !until.isSameDay(as: at) { return hours }
        let day = day(at, now: now, calendar: calendar)
        return at.clock == nil ? day : "\(day), \(hours)"
    }

    // MARK: - Fatti

    /// Un fatto col suo simbolo SF.
    public struct Fact: Equatable, Sendable {
        public let symbol: String
        public let text: String
    }

    /// I fatti di una riga, nell'ordine in cui si leggono.
    public static func facts(_ row: BoxRow) -> [Fact] {
        let shown: [(String, String, (String) -> String?)] = [
            ("place", "mappin.and.ellipse", { $0 }),
            ("guests", "person.2", { Int($0).map { counted($0, "1 invitato", "invitati") } }),
            ("attachment", "paperclip", { $0 }),
            ("from", "mappin.and.ellipse", { "Da \($0)" }),
            ("rain", "cloud.rain", { "Pioggia \($0)%" }),
            ("humidity", "humidity", { "Umidità \($0)%" }),
            ("wind", "wind", { "Vento \($0)" }),
            ("branch", "arrow.triangle.branch", { $0 }),
            ("commits", "checkmark", { "\($0) commit" }),
            ("visibility", "eye", {
                switch $0 {
                case "public": return "Pubblico: lo vedono tutti"
                case "internal": return "Interno: lo vede chi ha un account lì"
                default: return "Privato"
                }
            }),
            ("reel", "video", { "Reel · \($0)" }),
            ("story", "timer", { "Storia · \($0)" }),
            ("with", "person.2", { "con \($0)" }),
            ("likes", "heart", { Int($0).map { counted($0, "1 mi piace", "mi piace") } }),
            ("comments", "bubble.left", { Int($0).map { counted($0, "1 commento", "commenti") } }),
        ]
        return shown.compactMap { kind, symbol, say in
            row.facts[kind].flatMap(say).map { Fact(symbol: symbol, text: $0) }
        }
    }

    /// La riga sotto il nome di un file: «dom 20 dic · 2.4 MB».
    public static func file(_ row: BoxRow, now: Date = Date(), calendar: Calendar = .current) -> String {
        [
            row.at.map { day($0, now: now, calendar: calendar) },
            row.facts["size"].flatMap { Int($0) }.map(size),
            row.flags.contains("shared") ? "aperto a chi ha il link" : nil,
        ].compactMap { $0 }.joined(separator: " · ")
    }

    static func size(_ bytes: Int) -> String {
        if bytes < 1000 { return "\(bytes) B" }
        var value = Double(bytes)
        var unit = "B"
        for next in ["KB", "MB", "GB", "TB"] where value >= 1000 {
            value /= 1000
            unit = next
        }
        return String(format: "%.1f %@", value, unit)
    }

    /// «1 h 42 min».
    public static func trip(_ row: BoxRow) -> String? {
        guard let seconds = row.facts["seconds"].flatMap({ Int($0) }) else { return nil }
        let minutes = max(1, (seconds + 30) / 60)
        guard minutes >= 60 else { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    /// «143 km», «850 m».
    public static func distance(_ row: BoxRow) -> String? {
        guard let meters = row.facts["meters"].flatMap({ Int($0) }) else { return nil }
        if meters < 1000 { return "\(meters) m" }
        let km = Double(meters) / 1000
        return km < 10
            ? String(format: "%.1f km", km).replacingOccurrences(of: ".", with: ",")
            : "\(Int(km.rounded())) km"
    }

    /// Cosa fa una modifica al database: «colonna · in camere».
    public static func change(_ row: BoxRow) -> String {
        [
            things[row.facts["what"] ?? ""] ?? "oggetto",
            row.facts["table"].map { "in \($0)" },
            row.facts["columns"].flatMap { Int($0) }.map { counted($0, "1 colonna", "colonne") },
        ].compactMap { $0 }.joined(separator: " · ")
    }

    private static let things = [
        "table": "tabella", "column": "colonna", "index": "indice", "view": "vista",
        "function": "funzione", "trigger": "trigger", "type": "tipo", "policy": "regola di accesso",
        "rls": "accesso protetto", "rows": "righe",
    ]

    /// Cosa fa, detto a chi ascolta.
    public static func does(_ row: BoxRow) -> String {
        switch row.mark {
        case "add": return "Aggiunge"
        case "change": return "Cambia"
        case "remove": return "Toglie"
        case "protect": return "Protegge"
        default: return "Riscrive"
        }
    }
}

/// Una domanda già chiusa, com'è rimasta nella conversazione.
public struct ChatRecord: Equatable, Sendable {
    /// Com'è finita un'approvazione, o una domanda.
    public enum Outcome: Sendable { case answered, allowed, denied, undecided }

    public let isApproval: Bool
    public let title: String
    /// Cosa è stato risposto, una riga per domanda: «Tema: Blu».
    public let answers: [String]
    public let outcome: Outcome

    public static func parse(_ raw: LinkJSON?) -> ChatRecord? {
        guard case .object? = raw, let kind = raw?["kind"]?.string else { return nil }
        let title = raw?["title"]?.string ?? ""
        let answer = raw?["answer"]
        guard kind == "question" else {
            switch answer?["approval"]?.string {
            case "once":
                return ChatRecord(isApproval: true, title: title, answers: ["Consentito una volta"], outcome: .allowed)
            case "project":
                return ChatRecord(isApproval: true, title: title, answers: ["Sempre, per questo progetto"], outcome: .allowed)
            case .some:
                return ChatRecord(isApproval: true, title: title, answers: ["Non consentito"], outcome: .denied)
            case nil:
                return ChatRecord(isApproval: true, title: title, answers: ["Senza risposta"], outcome: .undecided)
            }
        }
        func closed(_ text: String) -> ChatRecord {
            ChatRecord(isApproval: false, title: title, answers: [text], outcome: .undecided)
        }
        guard let answer else { return closed("Senza risposta") }
        if answer["unseen"]?.bool == true { return closed("Nessuno la vedeva: ha deciso l'agente") }
        if answer["skipped"]?.bool == true { return closed("Saltata: decide l'agente") }
        let questions = raw?["questions"]?.array ?? []
        let lines = questions.compactMap { question -> String? in
            guard let asked = question["question"]?.string else { return nil }
            let picked = (answer["choices"]?[asked]?.array ?? []).compactMap(\.string)
            let said = (picked + [answer["texts"]?[asked]?.string].compactMap { $0 }).filter { !$0.isEmpty }
            guard !said.isEmpty else { return nil }
            let header = question["header"]?.string ?? ""
            let text = said.joined(separator: ", ")
            return header.isEmpty ? text : "\(header): \(text)"
        }
        return ChatRecord(isApproval: false, title: title, answers: lines, outcome: .answered)
    }
}
