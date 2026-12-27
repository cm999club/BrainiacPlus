// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI
import UIKit

/// Una voce della chat: la domanda della persona, una risposta, un errore o
/// una run intera dell'agente.
struct ChatEntryView: View {
    let entry: ChatEntry

    var body: some View {
        switch entry {
        case .message(let message): MessageBubble(message: message, showsTime: true)
        case .turn(_, let turn): TurnView(turn: turn)
        }
    }
}

/// Il giorno che si apre, fra due messaggi.
struct DayDivider: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.75))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(.white.opacity(0.08), in: Capsule())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Un messaggio: quelli della persona a destra; del Core a tutta larghezza,
/// formattati; un errore del computer in rosso.
struct MessageBubble: View {
    let message: PhoneChatMessage
    /// Chi risponde, per VoiceOver.
    var speaker = "Core"
    var showsTime = false

    var body: some View {
        if message.isUser {
            question
        } else {
            AnswerCard(
                text: message.content, isError: message.isError, speaker: speaker,
                facts: showsTime ? facts : nil)
        }
    }

    private var question: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(message.content)
                .textSelection(.enabled)
                .foregroundStyle(.white)
                .lineSpacing(3)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background { RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Neon.cool) }
            if let facts { FactsLine(text: facts) }
        }
        .padding(.leading, 48)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Tu: \(message.content)", facts].compactMap { $0 }.joined(separator: ", "))
    }

    private var facts: String? {
        guard showsTime else { return nil }
        let parts = [
            message.run == .added ? ChatCopy.addedMidRun : nil,
            message.at.map { ChatCopy.clock($0) },
            message.ms.map(ChatCopy.duration),
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Una run dell'agente: i passaggi chiusi in una riga, poi la risposta.
private struct TurnView: View {
    let turn: AgentTurn

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !turn.steps.isEmpty { StepsView(turn: turn) }
            if !turn.answer.isEmpty {
                AnswerCard(
                    text: turn.answer, isError: turn.isError, speaker: "Core",
                    note: turn.footnote, facts: turn.at.map { ChatCopy.clock($0) })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// «Ricerca nei file · Comando — 3 passaggi · 48 s»: un tocco li apre.
private struct StepsView: View {
    let turn: AgentTurn

    @State private var isOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { isOpen.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: turn.outcomes.last?.symbol ?? "brain")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Neon.lilac)
                    Text(ChatCopy.summary(turn)).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(ChatCopy.facts(turn))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                        .layoutPriority(1)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.6))
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(Neon.pane, in: Capsule())
                .overlay { Capsule().strokeBorder(Neon.violet.opacity(0.5), lineWidth: 1) }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(ChatCopy.summary(turn)), \(ChatCopy.facts(turn))")
            .accessibilityValue(isOpen ? "aperto" : "chiuso")
            if isOpen {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(turn.steps) { step in
                        if !step.prose.isEmpty {
                            RichReply(text: step.prose).foregroundStyle(.white.opacity(0.8)).font(.subheadline)
                        }
                        ForEach(Array(step.outcomes.enumerated()), id: \.offset) { OutcomeRow(outcome: $0.element) }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glass(radius: 18, stroke: .white.opacity(0.12))
            }
        }
    }
}

/// Uno strumento usato, con quello che ha risposto.
private struct OutcomeRow: View {
    let outcome: ToolOutcome

    /// Oltre, il risultato si legge sul computer.
    private static let maxChars = 2000

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: outcome.isOk ? outcome.symbol : "xmark.circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(outcome.isOk ? Neon.lilac : Neon.red)
                .frame(width: 20, height: 20)
                .accessibilityLabel(outcome.isOk ? "Riuscito" : "Non riuscito")
            VStack(alignment: .leading, spacing: 4) {
                Text(outcome.title).font(.subheadline.weight(.semibold))
                if let target = outcome.target {
                    Text(target).font(.footnote.monospaced()).foregroundStyle(Neon.peach).lineLimit(3)
                }
                if !outcome.output.isEmpty {
                    Text(outcome.output.prefix(Self.maxChars))
                        .font(.caption.monospaced())
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(12)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// La risposta su vetro, con l'ora e il pulsante per copiarla.
private struct AnswerCard: View {
    let text: String
    let isError: Bool
    let speaker: String
    var note: String?
    var facts: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            RichReply(text: text.isEmpty ? "…" : text)
                .foregroundStyle(.white)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { card }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(isError ? "Errore" : speaker)
            if let note {
                Text(note).font(.footnote).foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 8)
            }
            HStack {
                if let facts { FactsLine(text: facts) }
                Spacer(minLength: 0)
                if !text.isEmpty { CopyButton(text: text, label: ChatCopy.copyAnswer) }
            }
        }
    }

    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return ZStack {
            shape.fill(Neon.pane)
            shape.fill(isError ? Neon.red.opacity(0.22) : Color.white.opacity(0.06))
            shape.strokeBorder(isError ? Neon.red.opacity(0.5) : Color.white.opacity(0.14), lineWidth: 1)
        }
    }
}

private struct FactsLine: View {
    let text: String

    var body: some View {
        Text(text).font(.caption).foregroundStyle(.white.opacity(0.65)).padding(.horizontal, 8)
    }
}

/// Copia un testo e per un attimo lo dice.
struct CopyButton: View {
    let text: String
    let label: String
    var showsLabel = false

    @State private var copies = 0
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            copied = true
            copies += 1
            UIAccessibility.post(notification: .announcement, argument: ChatCopy.copied)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                if showsLabel { Text(copied ? ChatCopy.copied : label) }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(copied ? Neon.green : Neon.lilac)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .task(id: copies) {
            guard copied else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            copied = false
        }
    }
}

/// Una risposta del modello come testo formattato, con i suoi artefatti.
struct RichReply: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(ReplyPart.split(text).enumerated()), id: \.offset) { _, part in
                switch part {
                case .text(let text): MarkdownView(text: text)
                case .artifact(let artifact): ArtifactRow(artifact: artifact)
                }
            }
        }
    }
}

/// Il Markdown disegnato: titoli, elenchi, codice, tabelle, citazioni.
struct MarkdownView: View {
    let text: String

    var body: some View {
        let blocks = MarkdownBlock.parse(text)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                view(of: block).padding(.top, index == 0 ? 0 : gap(blocks[index - 1], block))
            }
        }
        .textSelection(.enabled)
    }

    /// Le voci di un elenco stanno vicine; un titolo sta vicino a quello che
    /// introduce e lontano da quello che lo precede.
    private func gap(_ previous: MarkdownBlock, _ block: MarkdownBlock) -> CGFloat {
        switch (previous, block) {
        case (.item, .item): return 6
        case (_, .heading): return 18
        case (.heading, _): return 8
        default: return 11
        }
    }

    @ViewBuilder private func view(of block: MarkdownBlock) -> some View {
        switch block {
        case .paragraph(let text):
            line(text)
        case .heading(let level, let text):
            line(text)
                .font(Self.heading(level))
                .accessibilityAddTraits(.isHeader)
        case .item(let marker, let depth, let checked, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                bullet(marker, depth, checked)
                line(text).opacity(checked == true ? 0.65 : 1)
            }
            .padding(.leading, CGFloat(depth) * 20)
        case .code(let language, let code):
            CodeBox(code: code, language: language)
        case .quote(let callout, let text):
            quote(callout, text)
        case .rule:
            GlassDivider()
        case .table(let rows):
            TableBox(rows: rows)
        }
    }

    private static func heading(_ level: Int) -> Font {
        switch level {
        case 1: return .title2.bold()
        case 2: return .title3.bold()
        default: return .headline
        }
    }

    private func line(_ text: String) -> some View {
        Text(MarkdownInk.styled(text))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func bullet(_ marker: String?, _ depth: Int, _ checked: Bool?) -> some View {
        if let checked {
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .foregroundStyle(checked ? Neon.green : Color.white.opacity(0.6))
                .accessibilityLabel(checked ? "Fatto" : "Da fare")
        } else {
            Text(marker ?? (depth == 0 ? "•" : "◦"))
                .fontWeight(.semibold)
                .foregroundStyle(depth == 0 ? Neon.orange : Neon.lilac)
                .fixedSize()
        }
    }

    private func quote(_ callout: String?, _ text: String) -> some View {
        let tint = Self.tints[callout ?? ""]
        return HStack(alignment: .top, spacing: 10) {
            if let tint {
                Image(systemName: tint.symbol).foregroundStyle(tint.color).accessibilityHidden(true)
            }
            line(text).opacity(tint == nil ? 0.8 : 1)
        }
        .padding(.vertical, tint == nil ? 2 : 10)
        .padding(.leading, 14)
        .padding(.trailing, tint == nil ? 0 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((tint?.color ?? Color.clear).opacity(0.12))
        .overlay(alignment: .leading) {
            Rectangle().fill(tint?.color ?? Neon.violet).frame(width: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: tint == nil ? 0 : 10, style: .continuous))
    }

    private static let tints: [String: (color: Color, symbol: String)] = [
        "note": (Neon.periwinkle, "info.circle"),
        "tip": (Neon.green, "lightbulb"),
        "important": (Neon.lilac, "exclamationmark.bubble"),
        "warning": (Neon.amber, "exclamationmark.triangle"),
        "caution": (Neon.red, "exclamationmark.octagon"),
    ]
}

/// Una riga coi suoi stili.
enum MarkdownInk {
    static func styled(_ text: String) -> AttributedString {
        MarkdownSpan.parse(text).reduce(into: AttributedString()) { $0 += styled($1) }
    }

    private static func styled(_ span: MarkdownSpan) -> AttributedString {
        // Dentro un grassetto può esserci altro: «**`endMatch` chiude**».
        if span.style == .bold {
            var inner = MarkdownSpan.parse(span.text).reduce(into: AttributedString()) { $0 += styled($1) }
            for run in inner.runs {
                inner[run.range].inlinePresentationIntent =
                    (run.inlinePresentationIntent ?? []).union(.stronglyEmphasized)
            }
            return inner
        }
        var piece = AttributedString(span.text)
        switch span.style {
        case .plain, .bold: break
        case .italic: piece.inlinePresentationIntent = .emphasized
        case .strike: piece.inlinePresentationIntent = .strikethrough
        case .code:
            piece.inlinePresentationIntent = .code
            piece.foregroundColor = Neon.peach
            piece.backgroundColor = Color.white.opacity(0.08)
        case .link:
            guard let url = span.webLink else { break }
            piece.link = url
            piece.foregroundColor = Neon.orange
            piece.underlineStyle = .single
        }
        return piece
    }
}

/// Un blocco di codice: scorre di lato, e un tocco lo copia.
struct CodeBox: View {
    let code: String
    var language: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language ?? ChatCopy.code).font(.caption.monospaced()).foregroundStyle(.white.opacity(0.65))
                Spacer(minLength: 8)
                CopyButton(text: code, label: ChatCopy.copyCode, showsLabel: true)
            }
            .padding(.horizontal, 14)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.white)
                    .fixedSize()
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            }
        }
        .background(Neon.night.opacity(0.85), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

/// Una tabella: se non ci sta, scorre di lato.
private struct TableBox: View {
    let rows: [[String]]

    var body: some View {
        let columns = rows.map(\.count).max() ?? 0
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { row, cells in
                    if row > 0 { Rectangle().fill(.white.opacity(0.1)).frame(height: 1) }
                    GridRow {
                        ForEach(0..<columns, id: \.self) { column in
                            Text(MarkdownInk.styled(column < cells.count ? cells[column] : ""))
                                .font(row == 0 ? Font.subheadline.bold() : Font.subheadline)
                                .frame(maxWidth: 240, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                        }
                    }
                    .background(row == 0 ? Neon.violet.opacity(0.22) : Color.clear)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Un artefatto nella risposta: una riga che lo apre.
private struct ArtifactRow: View {
    let artifact: ChatArtifact

    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 12) {
                SymbolTile(symbol: artifact.isDocument ? "doc.text" : "curlybraces", tint: Neon.peach)
                VStack(alignment: .leading, spacing: 2) {
                    Text(artifact.title).font(.body.weight(.semibold)).lineLimit(2)
                    Text(artifact.isComplete ? artifact.kind : "Sta scrivendo…")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Neon.peach)
            }
            .multilineTextAlignment(.leading)
            .padding(12)
            .glass(radius: 18, stroke: Neon.orange.opacity(0.4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $isOpen) { ArtifactSheet(artifact: artifact) }
    }
}

/// L'artefatto aperto: un documento si legge formattato, il resto com'è.
private struct ArtifactSheet: View {
    let artifact: ChatArtifact

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Eyebrow(text: artifact.kind)
                    Text(artifact.title).font(.title3.bold()).lineLimit(2).accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 8)
                CopyButton(text: artifact.content, label: ChatCopy.copyCode)
                ShareLink(item: artifact.content) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Neon.lilac)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Condividi")
                RoundButton(title: "Chiudi", symbol: "xmark") { dismiss() }
            }
            .padding(20)
            ScrollView {
                Group {
                    if artifact.isDocument {
                        MarkdownView(text: artifact.content)
                    } else {
                        CodeBox(code: artifact.content, language: artifact.language ?? artifact.kind)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
                .readableColumn(760)
            }
        }
        .foregroundStyle(.white)
        .background { CosmicBackdrop() }
        .preferredColorScheme(.dark)
    }
}
#endif
