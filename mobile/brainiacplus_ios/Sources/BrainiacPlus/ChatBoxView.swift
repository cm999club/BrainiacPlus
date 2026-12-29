// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// Un box sotto la risposta: il segno e il nome del servizio, cosa ha
/// trovato, e il contenuto disegnato per quello che è.
struct ChatBoxView: View {
    let box: ChatBox

    /// Le righe che si vedono prima di «Mostra altri».
    private static let firstRows = 6

    @State private var showsAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            GlassDivider()
            VStack(alignment: .leading, spacing: 14) {
                content
                notes
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .glass(radius: 14, stroke: .white.opacity(0.16))
    }

    // MARK: - In cima

    private var header: some View {
        HStack(spacing: 12) {
            ServiceTile(icon: box.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(BoxCopy.name(box)).font(.caption).foregroundStyle(.white.opacity(0.7))
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let fine = BoxCopy.outcome(box) {
                        Image(systemName: fine ? "checkmark" : "exclamationmark.triangle")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(fine ? Neon.green : Neon.amber)
                            .accessibilityHidden(true)
                    }
                    Text(BoxCopy.headline(box)).font(.headline).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if let link = box.link { OpenLink(link: link, title: "Apri in \(BoxCopy.name(box))") }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 12)
    }

    // MARK: - Il contenuto

    @ViewBuilder private var content: some View {
        switch box.kind {
        case .events:
            list(spacing: 10) { index, row in EventLine(row: row, isFirstOfDay: isFirstOfDay(index)) }
        case .conversation:
            VStack(spacing: 8) {
                ForEach(Array(box.rows.enumerated()), id: \.offset) { ChatBubbleLine(row: $0.element) }
            }
        case .message:
            if let text = box.text { WhatsAppBubble(text: text, isMine: true) }
        case .table, .answers, .tables:
            if let table = box.table {
                if box.icon == "analytics", let bars = table.bars {
                    BarList(table: table, bars: bars)
                } else {
                    DataTable(title: BoxCopy.headline(box), columns: table.columns, rows: table.rows, numeric: table.numeric)
                }
            }
        case .slides:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                ForEach(Array(box.rows.enumerated()), id: \.offset) { SlideTile(row: $0.element) }
            }
        case .route:
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(box.rows.enumerated()), id: \.offset) { index, row in
                    // La prima riga è «Da …», poi la strada migliore.
                    let isBest = index == (box.rows.first?.facts["from"] == nil ? 0 : 1)
                    if let trip = BoxCopy.trip(row) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(trip).font(isBest ? .title.bold() : .headline)
                            Text(BoxCopy.distance(row) ?? "").foregroundStyle(.white.opacity(0.7))
                        }
                        .accessibilityElement(children: .combine)
                    } else {
                        FactsRow(facts: BoxCopy.facts(row))
                    }
                }
            }
        case .weather:
            if let row = box.rows.first { WeatherLine(row: row, sky: box.text) }
        case .code:
            if let text = box.text { CodeBox(code: text) }
            if let error = box.error {
                Text(error).font(.footnote.monospaced()).foregroundStyle(Neon.amber)
            }
        case .document, .mail:
            ForEach(Array(box.rows.enumerated()), id: \.offset) { BoxLine(row: $0.element, kind: box.kind) }
            if let text = box.text { LongText(text: text) }
        case .migration:
            list(spacing: 12) { _, row in ChangeLine(row: row) }
        case .form:
            if let text = box.text { Text(text).font(.subheadline).foregroundStyle(.white.opacity(0.75)) }
            list(spacing: 12) { _, row in BoxLine(row: row, kind: box.kind) }
        case .github, .done, .busy, .mails, .files, .tasks, .people, .places, .results, .chats, .web:
            list(spacing: 14) { _, row in BoxLine(row: row, kind: box.kind) }
        }
    }

    /// Le righe, le prime e poi tutte.
    private func list<Line: View>(
        spacing: CGFloat, @ViewBuilder line: @escaping (Int, BoxRow) -> Line
    ) -> some View {
        let hidden = box.rows.count - Self.firstRows
        let shown = showsAll || hidden <= 1 ? box.rows : Array(box.rows.prefix(Self.firstRows))
        return VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(shown.enumerated()), id: \.offset) { line($0.offset, $0.element) }
            if hidden > 1 {
                Button(showsAll ? BoxCopy.showLess : BoxCopy.showMore(hidden)) { showsAll.toggle() }
                    .buttonStyle(.neon(.quiet, .small))
            }
        }
    }

    private func isFirstOfDay(_ index: Int) -> Bool {
        guard index > 0, let day = box.rows[index].at, let before = box.rows[index - 1].at else { return true }
        return !day.isSameDay(as: before)
    }

    // MARK: - In fondo

    @ViewBuilder private var notes: some View {
        if let action = box.action { LinkPill(action: action) }
        if box.flags.contains("captionLost") { warning(BoxCopy.captionLost) }
        if box.kind == .migration {
            if box.flags.contains("losesData") { warning(BoxCopy.losesData) }
            small(BoxCopy.applyOnComputer)
        }
        if box.kind == .message {
            if let at = box.at {
                small("Parte: \([BoxCopy.day(at), at.clock].compactMap { $0 }.joined(separator: ", "))")
            }
            if box.change == "draft" { small(BoxCopy.draftWhere) }
        }
        if box.hasMore { small(BoxCopy.more) }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.subheadline)
            .foregroundStyle(Neon.amber)
    }

    private func small(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.7))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Il segno ufficiale di un servizio, com'è, sul suo quadrato bianco; per
/// quello che non ne ha uno, un simbolo.
private struct ServiceTile: View {
    let icon: String

    private static let symbols = ["web": "globe", "database": "cylinder.split.1x2"]

    var body: some View {
        if Self.symbols[icon] == nil, let image = Art.image("app-\(icon)", type: "png") {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .padding(6)
                .frame(width: 40, height: 40)
                .background(.white, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
        } else {
            SymbolTile(symbol: Self.symbols[icon] ?? "puzzlepiece.extension")
        }
    }
}

/// Apre una pagina fuori dall'app.
private struct OpenLink: View {
    let link: URL
    let title: String
    var symbol = "arrow.up.right.square"

    var body: some View {
        Link(destination: link) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(Neon.lilac)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }
}

/// Un pulsante che apre una pagina: «Entra in Meet».
private struct LinkPill: View {
    let action: BoxAction

    var body: some View {
        Link(destination: action.link) {
            Label(BoxCopy.action(action), systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Neon.violet.opacity(0.28), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Neon.lilac.opacity(0.6), lineWidth: 1) }
                .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
    }

    private var symbol: String {
        switch action.kind {
        case "meet": return "video"
        case "directions": return "arrow.triangle.turn.up.right.diamond"
        default: return "arrow.up.right.square"
        }
    }
}

/// La prima lettera di un nome, in un cerchio del suo colore.
private struct Initial: View {
    let name: String

    private static let tints = [Neon.green, Neon.lilac, Neon.peach, Neon.periwinkle, Neon.coral]

    var body: some View {
        // La stessa persona ha sempre lo stesso colore.
        let tint = Self.tints[name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % Self.tints.count]
        Text(name.first.map { String($0).uppercased() } ?? "?")
            .font(.subheadline.bold())
            .foregroundStyle(tint)
            .frame(width: 36, height: 36)
            .background(tint.opacity(0.2), in: Circle())
            .accessibilityHidden(true)
    }
}

/// I fatti piccoli di una riga, col loro simbolo.
private struct FactsRow: View {
    let facts: [BoxCopy.Fact]

    var body: some View {
        Flow(spacing: 12) {
            ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: fact.symbol).accessibilityHidden(true)
                    Text(fact.text)
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.75))
            }
        }
    }
}

/// Una riga di un elenco: chi o cosa, il resto sotto, l'ora e un'azione.
private struct BoxLine: View {
    let row: BoxRow
    let kind: ChatBox.Kind

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            mark
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let title {
                        Text(title)
                            .font(.body.weight(.semibold))
                            .strikethrough(isDone)
                            .opacity(isDone ? 0.65 : 1)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if let time { Text(time).font(.caption).foregroundStyle(.white.opacity(0.7)).fixedSize() }
                    if row.flags.contains("unread") {
                        Circle().fill(Neon.lilac).frame(width: 8, height: 8).accessibilityLabel("Da leggere")
                    }
                }
                under
                if !facts.isEmpty { FactsRow(facts: facts) }
                if let action = row.action, action.kind != "directions" { LinkPill(action: action) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            trailing
        }
        .padding(.leading, row.flags.contains("sub") ? 24 : 0)
    }

    private var isDone: Bool { row.flags.contains("done") }

    private var facts: [BoxCopy.Fact] { BoxCopy.facts(row) }

    private var title: String? {
        guard let title = row.title else { return nil }
        guard title.isEmpty else { return title }
        return kind == .mails ? "Senza oggetto" : "Senza titolo"
    }

    private var time: String? {
        switch kind {
        case .mails, .mail, .chats, .results: return row.at.map { BoxCopy.recent($0) }
        default: return nil
        }
    }

    // MARK: - Davanti

    @ViewBuilder private var mark: some View {
        switch kind {
        case .tasks:
            Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isDone ? Neon.green : Color.white.opacity(0.7))
                .accessibilityLabel(isDone ? "Fatta" : "Da fare")
        case .files:
            SymbolTile(symbol: Self.files[row.mark ?? ""] ?? "doc", size: 36)
        case .places, .form:
            Text(row.mark ?? "")
                .font(.subheadline.bold())
                .foregroundStyle(Neon.peach)
                .frame(minWidth: 26, minHeight: 26)
                .background(Neon.orange.opacity(0.18), in: Circle())
                .accessibilityHidden(true)
        case .web:
            Initial(name: row.detail ?? "")
        default:
            if row.mark == "person" { Initial(name: row.title ?? "") }
        }
    }

    private static let files = [
        "folder": "folder", "doc": "doc.text", "sheet": "tablecells", "slides": "rectangle.on.rectangle",
        "form": "list.bullet.rectangle", "pdf": "doc.richtext", "image": "photo", "video": "film", "audio": "waveform",
    ]

    // MARK: - Sotto

    @ViewBuilder private var under: some View {
        switch kind {
        case .files:
            quiet(BoxCopy.file(row))
        case .busy:
            quiet(row.flags.contains("free") ? "Libero" : BoxCopy.moment(row))
        case .done:
            quiet(BoxCopy.moment(row))
            quiet(row.detail)
        case .tasks:
            quiet(row.at.map { "Scadenza: \(BoxCopy.day($0))" })
            quiet(row.note)
        case .form:
            quiet(row.flags.contains("required") ? "Obbligatoria" : nil)
        case .mail:
            quiet(row.detail.map { "A \($0)" })
        case .web:
            if let site = row.detail { Text(site).font(.footnote).foregroundStyle(Neon.lilac) }
            quiet(row.note)
        case .mails:
            if let subject = row.detail { Text(subject).font(.subheadline) }
            quiet(row.note, lines: 2)
        case .people:
            quiet(row.detail)
            if let ways = row.note { Text(ways).font(.subheadline).textSelection(.enabled) }
        default:
            quiet(row.detail)
            quiet(row.note)
        }
    }

    @ViewBuilder private func quiet(_ text: String?, lines: Int = 4) -> some View {
        if let text, !text.isEmpty {
            Text(text).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(lines)
        }
    }

    // MARK: - In fondo

    @ViewBuilder private var trailing: some View {
        if let unread = row.facts["unread"] {
            Text(unread)
                .font(.caption.bold())
                .foregroundStyle(Neon.night)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Neon.green, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityLabel("\(unread) non letti")
        }
        if let action = row.action, action.kind == "directions" {
            OpenLink(link: action.link, title: BoxCopy.action(action), symbol: "arrow.triangle.turn.up.right.diamond")
        } else if let link = row.link {
            OpenLink(link: link, title: "Apri \(row.title ?? "")")
        }
    }
}

/// Un impegno: il giorno a sinistra, una volta sola, e cosa c'è accanto.
private struct EventLine: View {
    let row: BoxRow
    let isFirstOfDay: Bool

    var body: some View {
        let isOff = row.flags.contains("cancelled")
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                if isFirstOfDay, let at = row.at {
                    Text(BoxCopy.weekday(at)).font(.caption.weight(.semibold)).foregroundStyle(Neon.lilac)
                    Text("\(at.day)").font(.title2.bold())
                    Text(BoxCopy.month(at)).font(.caption).foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(width: 58)
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.body.weight(.semibold)).strikethrough(isOff)
                if let hours = BoxCopy.hours(row) {
                    Text(isOff ? "\(hours) · Annullato" : hours).font(.subheadline)
                }
                if !isOff {
                    let facts = BoxCopy.facts(row)
                    if !facts.isEmpty { FactsRow(facts: facts) }
                    if let action = row.action { LinkPill(action: action) }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isOff ? Color.white.opacity(0.05) : Neon.violet.opacity(0.24),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .opacity(isOff ? 0.75 : 1)
        }
    }

    private var title: String {
        guard let title = row.title, !title.isEmpty else { return "Senza titolo" }
        return title
    }
}

/// Un messaggio di WhatsApp nella sua nuvoletta, con chi e quando.
private struct ChatBubbleLine: View {
    let row: BoxRow

    var body: some View {
        WhatsAppBubble(
            text: row.note ?? "", isMine: row.flags.contains("mine"), author: row.title,
            time: row.at.map { at in
                let day = BoxCopy.recent(at)
                return day == at.clock ? day : [day, at.clock].compactMap { $0 }.joined(separator: ", ")
            })
    }
}

private struct WhatsAppBubble: View {
    let text: String
    let isMine: Bool
    var author: String?
    var time: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let author { Text(author).font(.caption.weight(.semibold)).foregroundStyle(Neon.green) }
            Text(text).font(.subheadline).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if let time {
                Text(time).font(.caption2).foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            isMine ? Neon.green.opacity(0.22) : Color.white.opacity(0.1),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .frame(maxWidth: 420, alignment: isMine ? .trailing : .leading)
        .padding(isMine ? .leading : .trailing, 36)
        .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([isMine ? "Tu" : author, text, time].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Una modifica al database, col segno di cosa fa.
private struct ChangeLine: View {
    let row: BoxRow

    var body: some View {
        HStack(spacing: 12) {
            SymbolTile(symbol: look.symbol, tint: look.tint, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title ?? "").font(.body.weight(.semibold))
                Text(BoxCopy.change(row)).font(.footnote).foregroundStyle(.white.opacity(0.75))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(BoxCopy.does(row)) \(row.title ?? ""), \(BoxCopy.change(row))")
    }

    private var look: (symbol: String, tint: Color) {
        switch row.mark {
        case "add": return ("plus", Neon.green)
        case "remove": return ("trash", Neon.red)
        case "protect": return ("checkmark.shield", Neon.lilac)
        default: return ("pencil", Neon.amber)
        }
    }
}

private struct SlideTile: View {
    let row: BoxRow

    var body: some View {
        let title = row.title ?? ""
        VStack(alignment: .leading, spacing: 4) {
            Text(row.mark ?? "").font(.caption.bold()).foregroundStyle(Neon.lilac)
            Text(title.isEmpty ? "Senza titolo" : title).font(.subheadline.weight(.semibold)).lineLimit(3)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
        .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct WeatherLine: View {
    let row: BoxRow
    let sky: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                if let now = row.facts["now"] { Text("\(now)°").font(.system(size: 46, weight: .bold)) }
                VStack(alignment: .leading, spacing: 2) {
                    if let sky { Text(sky).font(.headline) }
                    if let feels = row.facts["feels"] { quiet("Percepita \(feels)°") }
                    if let min = row.facts["min"], let max = row.facts["max"] { quiet("\(min)° – \(max)°") }
                }
            }
            .accessibilityElement(children: .combine)
            FactsRow(facts: BoxCopy.facts(row))
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(.white.opacity(0.75))
    }
}

/// Un nome e un numero per riga, con la barra di quanto pesa.
private struct BarList: View {
    let table: BoxTable
    let bars: [Double]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(table.columns[0])
                Spacer()
                Text(table.columns[1])
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(0.7))
            ForEach(Array(zip(table.rows, bars).enumerated()), id: \.offset) { _, line in
                VStack(spacing: 5) {
                    HStack {
                        Text(line.0[0]).font(.subheadline)
                        Spacer(minLength: 8)
                        Text(line.0[1]).font(.subheadline.bold().monospacedDigit())
                    }
                    Bar(value: line.1, tint: AnyShapeStyle(Neon.lilac))
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Un testo lungo: l'inizio, e un tocco per il resto.
private struct LongText: View {
    let text: String

    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text)
                .font(.subheadline)
                .lineSpacing(3)
                .lineLimit(isOpen ? nil : 8)
                .textSelection(.enabled)
            if text.count > 400 || text.filter({ $0 == "\n" }).count > 8 {
                Button(isOpen ? BoxCopy.showLess : "Leggi tutto") { isOpen.toggle() }
                    .buttonStyle(.neon(.quiet, .small))
            }
        }
    }
}

// MARK: - Tabelle

/// Una tabella: se non ci sta scorre di lato, e un tocco la apre a tutto
/// schermo.
struct DataTable: View {
    var title = "Tabella"
    let columns: [String]
    let rows: [[String]]
    var numeric: Set<Int> = []

    @State private var isOpen = false
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                TableGrid(columns: columns, rows: rows, numeric: numeric)
            }
            if sizeClass == .compact && columns.count > 2 {
                Button { isOpen = true } label: {
                    Label(BoxCopy.openTable, systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Neon.lilac)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .sheet(isPresented: $isOpen) {
            TableSheet(title: title, columns: columns, rows: rows, numeric: numeric)
        }
    }
}

private struct TableGrid: View {
    let columns: [String]
    let rows: [[String]]
    let numeric: Set<Int>
    var widest: CGFloat = 200

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            line(columns, isHeader: true)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, cells in
                Rectangle().fill(.white.opacity(0.1)).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                line(cells, isHeader: false)
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(.white.opacity(0.14), lineWidth: 1).allowsHitTesting(false) }
    }

    private func line(_ cells: [String], isHeader: Bool) -> some View {
        GridRow {
            ForEach(columns.indices, id: \.self) { column in
                Text(MarkdownInk.styled(column < cells.count ? cells[column] : ""))
                    .font(isHeader ? Font.subheadline.bold() : Font.subheadline)
                    .multilineTextAlignment(numeric.contains(column) ? .trailing : .leading)
                    .frame(maxWidth: widest, alignment: numeric.contains(column) ? .trailing : .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .gridColumnAlignment(numeric.contains(column) ? .trailing : .leading)
            }
        }
        .background(isHeader ? Neon.violet.opacity(0.22) : Color.clear)
    }
}

/// La tabella da sola, che scorre in ogni verso.
private struct TableSheet: View {
    let title: String
    let columns: [String]
    let rows: [[String]]
    let numeric: Set<Int>

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title).font(.title3.bold()).lineLimit(2).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                RoundButton(title: "Chiudi", symbol: "xmark") { dismiss() }
            }
            .padding(20)
            ScrollView([.horizontal, .vertical]) {
                TableGrid(columns: columns, rows: rows, numeric: numeric, widest: 320)
                    .textSelection(.enabled)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 32)
            }
            .defaultScrollAnchor(.topLeading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(.white)
        .background { CosmicBackdrop() }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Domande già chiuse

/// Una domanda, o un permesso, com'è finita.
struct RecordTile: View {
    let record: ChatRecord

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SymbolTile(symbol: record.isApproval ? "checkmark.shield" : "questionmark.bubble", tint: tint, size: 34)
            VStack(alignment: .leading, spacing: 6) {
                Text(record.title).font(.subheadline).foregroundStyle(.white.opacity(0.85))
                ForEach(record.answers, id: \.self) { answer in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: symbol).font(.caption.bold()).accessibilityHidden(true)
                        Text(answer).font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(tint)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 12, stroke: tint.opacity(0.4))
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        switch record.outcome {
        case .answered: return Neon.lilac
        case .allowed: return Neon.green
        case .denied: return Neon.red
        case .undecided: return .white.opacity(0.75)
        }
    }

    private var symbol: String {
        switch record.outcome {
        case .answered, .allowed: return "checkmark"
        case .denied: return "xmark"
        case .undecided: return "minus"
        }
    }
}
#endif
