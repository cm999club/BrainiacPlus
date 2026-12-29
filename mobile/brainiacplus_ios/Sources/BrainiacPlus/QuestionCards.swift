// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// Quello che aspetta la persona, disegnato per quello che è: il browser da
/// prendere, una domanda, un invio WhatsApp da confermare, o un'approvazione
/// che si dà sul computer. La stessa in «Agenti» e dentro la chat.
struct InteractionCard: View {
    let item: PhoneInteractionItem
    let session: SessionClient

    var body: some View {
        if item.answerable, let handoff = item.handoff {
            HandoffCard(item: item, handoff: handoff, session: session)
        } else if item.answerable {
            QuestionCard(item: item, session: session)
        } else if item.phoneDecides {
            DecisionCard(item: item, session: session)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.headline)
                Hint(text: ComputerCopy.approvalOnComputer)
            }
        }
    }
}

/// La stessa cosa in fondo alla conversazione, sul suo vetro.
struct ChatInteraction: View {
    let item: PhoneInteractionItem
    let session: SessionClient

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(
                item.isApproval && item.phoneDecides ? ComputerCopy.confirmWhatsApp : ComputerCopy.coreAsks,
                systemImage: item.isApproval ? "exclamationmark.shield" : "hand.raised"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(tint)
            InteractionCard(item: item, session: session)
            if !session.canAnswer && !item.isApproval { Hint(text: ComputerCopy.readOnlyAnswers) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 14, stroke: tint.opacity(0.55))
    }

    private var tint: Color { item.isApproval ? Neon.amber : Neon.lilac }
}

/// Le domande del Core, una alla volta: si sceglie fra le opzioni, o si
/// scrive in «Altro…» dove la domanda lo permette. La scelta consigliata lo
/// dice, e una scelta con l'anteprima la mostra. Senza il permesso del
/// computer si legge soltanto.
private struct QuestionCard: View {
    let item: PhoneInteractionItem
    let session: SessionClient

    @State private var step = 0
    @State private var picks: [String: [String]] = [:]
    @State private var texts: [String: String] = [:]
    @State private var sending = false

    private var question: PhoneQuestionItem { item.questions[min(step, item.questions.count - 1)] }

    private var isLast: Bool { step >= item.questions.count - 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                if !question.header.isEmpty { Tag(text: question.header) }
                Spacer(minLength: 0)
                if item.questions.count > 1 { steps }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(question.question)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if question.multiSelect {
                    Text(ComputerCopy.pickMany).font(.subheadline).foregroundStyle(.white.opacity(0.7))
                }
                if let project = ComputerCopy.projectName(item.project) {
                    Text(project).font(.caption).foregroundStyle(.white.opacity(0.7))
                }
            }
            VStack(spacing: 10) {
                ForEach(question.options, id: \.label) { choice($0) }
            }
            if let shown = previewed, let preview = shown.preview {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(ComputerCopy.preview): \(shown.label)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Neon.lilac)
                    CodeBox(code: preview)
                }
            }
            if question.allowText {
                TextField(ComputerCopy.otherAnswer, text: text, axis: .vertical)
                    .lineLimit(1...4)
                    .fieldGlass()
                    .disabled(!session.canAnswer)
            }
            if session.canAnswer { buttons }
        }
    }

    // MARK: - Passi

    private var steps: some View {
        HStack(spacing: 6) {
            ForEach(Array(item.questions.enumerated()), id: \.offset) { index, question in
                let done = isAnswered(question)
                Button { step = index } label: {
                    Group {
                        if done && index != step {
                            Image(systemName: "checkmark")
                        } else {
                            Text("\(index + 1)")
                        }
                    }
                    .font(.footnote.bold())
                    .frame(width: 32, height: 32)
                    .background(index == step ? Neon.violet : Color.white.opacity(0.1), in: Circle())
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Domanda \(index + 1) di \(item.questions.count), \(question.header)")
                .accessibilityValue(done ? "risposta data" : "senza risposta")
                .accessibilityAddTraits(index == step ? .isSelected : [])
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 10) {
            if item.canSkip {
                Button(ComputerCopy.skip) { settle { await session.skip(item) } }
                    .buttonStyle(.neon(.quiet))
            }
            Spacer(minLength: 0)
            if isLast {
                Button(sending ? "Invio…" : ComputerCopy.send) {
                    settle { await session.answer(item, picks: picks, texts: texts) }
                }
                .buttonStyle(.neon(.warm))
                .disabled(!InteractionAnswerParams.isComplete(item, picks: picks, texts: texts))
            } else {
                Button(ComputerCopy.next) { step += 1 }
                    .buttonStyle(.neon(.warm))
                    .disabled(!isAnswered(question))
            }
        }
        .disabled(sending)
    }

    private func settle(_ act: @escaping @MainActor () async -> Bool) {
        sending = true
        Task {
            _ = await act()
            sending = false
        }
    }

    // MARK: - Scelte

    /// La scelta di cui si vede l'anteprima: quella presa, o la consigliata,
    /// o la prima che ne ha una.
    private var previewed: PhoneOptionItem? {
        let withPreview = question.options.filter { $0.preview?.isEmpty == false }
        let picked = picks[question.question] ?? []
        if let chosen = question.options.last(where: { picked.contains($0.label) }) {
            return chosen.preview?.isEmpty == false ? chosen : nil
        }
        return withPreview.first(where: \.isRecommended) ?? withPreview.first
    }

    private func choice(_ option: PhoneOptionItem) -> some View {
        let picked = picks[question.question]?.contains(option.label) == true
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return Button { toggle(option.label) } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: picked
                    ? (question.multiSelect ? "checkmark.square.fill" : "largecircle.fill.circle")
                    : (question.multiSelect ? "square" : "circle"))
                    .foregroundStyle(picked ? Neon.peach : Neon.lilac)
                VStack(alignment: .leading, spacing: 3) {
                    Flow(spacing: 8) {
                        Text(option.label).font(.body.weight(.semibold))
                        if option.isRecommended {
                            Label(ComputerCopy.recommended, systemImage: "star.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Neon.green)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Neon.green.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                    if let description = option.description, !description.isEmpty {
                        Text(description).font(.subheadline).foregroundStyle(.white.opacity(0.75))
                    }
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(picked ? Neon.coral.opacity(0.28) : .white.opacity(0.08), in: shape)
            .overlay { shape.strokeBorder(picked ? Neon.coral : .white.opacity(0.14), lineWidth: 1) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(!session.canAnswer || sending)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private var text: Binding<String> {
        let key = question.question
        return Binding(
            get: { texts[key] ?? "" },
            set: { texts[key] = String($0.prefix(InteractionAnswerParams.maxText)) }
        )
    }

    private func isAnswered(_ question: PhoneQuestionItem) -> Bool {
        InteractionAnswerParams.isAnswered(
            question, picks: picks[question.question] ?? [], text: texts[question.question])
    }

    private func toggle(_ label: String) {
        var chosen = picks[question.question] ?? []
        if question.multiSelect {
            if let index = chosen.firstIndex(of: label) { chosen.remove(at: index) } else { chosen.append(label) }
        } else {
            chosen = [label]
        }
        picks[question.question] = chosen
    }
}

/// Un invio WhatsApp che la persona ha chiesto al Core: si legge il
/// messaggio com'è e si decide «Invia» o «Non inviare». L'unica
/// approvazione che il computer lascia decidere al telefono.
private struct DecisionCard: View {
    let item: PhoneInteractionItem
    let session: SessionClient

    @State private var sending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(item.title).font(.headline)
            if let detail = item.detail, !detail.isEmpty {
                Text(detail)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Neon.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            if session.canAnswer {
                HStack(spacing: 10) {
                    Button("Invia") { decide(true) }.buttonStyle(.neon(.warm))
                    Button("Non inviare", role: .destructive) { decide(false) }.buttonStyle(.neon(.danger))
                }
                .disabled(sending)
            }
        }
    }

    private func decide(_ approve: Bool) {
        sending = true
        Task {
            _ = await session.decide(item, approve: approve)
            sending = false
        }
    }
}
#endif
