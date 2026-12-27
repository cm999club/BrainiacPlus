// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// Chi lavora sul computer e cosa aspetta una risposta: le domande del Core,
/// gli agenti con i loro aiutanti, gli errori recenti. Le approvazioni
/// restano sul computer, salvo l'invio di un messaggio WhatsApp.
struct AgentsView: View {
    let session: SessionClient

    @Environment(Router.self) private var router

    var body: some View {
        Page(
            title: AppSection.agents.title,
            subtitle: BoardCopy.headline(session.status, waiting: session.interactions.count),
            actions: [PageAction(title: AutomationCopy.title, symbol: AppSection.automations.icon) {
                router.go(.automations)
            }],
            refresh: { await session.refresh() }
        ) {
            LinkCard(session: session)
            if !session.interactions.isEmpty { questions }
            if let status = session.status {
                Columns(from: 820, share: 0.6) {
                    if status.agents.isEmpty { quiet(status) }
                    ForEach(status.agents, id: \.id) { AgentCard(agent: $0) }
                } trailing: {
                    core(status)
                    if !status.errors.isEmpty { errors(status.errors) }
                }
            }
        }
    }

    // MARK: - Aspettano te

    private var questions: some View {
        GlassSection(title: "Aspettano te", symbol: "hand.raised.fill") {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(session.interactions, id: \.id) { item in
                    if item.id != session.interactions.first?.id { GlassDivider() }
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
                if !session.canAnswer { Hint(text: ComputerCopy.readOnlyAnswers) }
            }
        }
    }

    // MARK: - Chi lavora

    private func quiet(_ status: PhoneStatusItem) -> some View {
        HStack(spacing: 16) {
            Lei(pose: status.busy ? .thinking : .idle, height: 190)
            VStack(alignment: .leading, spacing: 6) {
                Text("Nessun agente in coda").font(.title3.bold())
                Hint(text: "Chiedi qualcosa di grande nella chat di un progetto: il computer lo affida a un agente e lo vedi lavorare qui.")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private func core(_ status: PhoneStatusItem) -> some View {
        GlassSection(title: "Il Core", symbol: "sparkles") {
            HStack(spacing: 12) {
                ModelMark(model: status.engine?.model)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ComputerCopy.core(status)).font(.body.weight(.semibold))
                    if let engine = ComputerCopy.engine(status.engine) {
                        Text(engine).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            Hint(text: "La scheda grafica regge un lavoro alla volta: gli altri aspettano in coda.")
        }
    }

    private func errors(_ errors: [PhoneErrorItem]) -> some View {
        GlassSection(title: "Errori recenti", symbol: "exclamationmark.triangle") {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(errors.enumerated()), id: \.offset) { index, error in
                    if index > 0 { GlassDivider() }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(error.text).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                        let place = place(error)
                        if !place.isEmpty { Text(place).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
    }

    private func place(_ error: PhoneErrorItem) -> String {
        [error.where_, ComputerCopy.projectName(error.project), error.at.map { ChatCopy.since($0, now: Date()) }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Un agente in coda o al lavoro, coi suoi aiutanti.
private struct AgentCard: View {
    let agent: PhoneAgentItem

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                SymbolTile(symbol: "person.fill", tint: agent.running ? Neon.coral : Neon.lilac, size: 46)
                VStack(alignment: .leading, spacing: 4) {
                    Text(agent.prompt.isEmpty ? "Un compito" : agent.prompt)
                        .font(.headline)
                        .lineLimit(4)
                    Text(BoardCopy.agent(agent)).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if agent.running { ProgressView() }
            }
            if !agent.subagents.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    GlassDivider()
                    ForEach(Array(agent.subagents.enumerated()), id: \.offset) { _, helper in
                        HStack(spacing: 10) {
                            Circle()
                                .fill(helper.status == "running" ? Neon.coral : .white.opacity(0.3))
                                .frame(width: 8, height: 8)
                                .accessibilityHidden(true)
                            Text(helper.title).font(.subheadline)
                            Spacer(minLength: 8)
                            Text(ComputerCopy.agentStatus(helper.status)).font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(stroke: agent.running ? Neon.orange.opacity(0.5) : .white.opacity(0.18))
    }
}

/// Una domanda del Core: si sceglie fra le opzioni, o si scrive in
/// «Altro…» dove la domanda lo permette, e si invia. Senza il permesso del
/// computer si legge soltanto. Le approvazioni restano sul computer.
private struct QuestionCard: View {
    let item: PhoneInteractionItem
    let session: SessionClient

    @State private var picks: [String: [String]] = [:]
    @State private var texts: [String: String] = [:]
    @State private var sending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.headline)
                if let project = ComputerCopy.projectName(item.project) {
                    Text(project).font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(item.questions, id: \.question) { question in
                VStack(alignment: .leading, spacing: 10) {
                    Text(question.question).font(.body.weight(.semibold))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 10, alignment: .top)], spacing: 10) {
                        ForEach(question.options, id: \.label) { option in
                            choice(option, in: question)
                        }
                    }
                    if question.allowText {
                        TextField(ComputerCopy.otherAnswer, text: textBinding(question), axis: .vertical)
                            .lineLimit(1...4)
                            .fieldGlass()
                            .disabled(!session.canAnswer)
                    }
                }
            }
            if session.canAnswer {
                Button(sending ? "Invio…" : "Rispondi") {
                    sending = true
                    Task {
                        _ = await session.answer(item, picks: picks, texts: texts)
                        sending = false
                    }
                }
                .buttonStyle(.neon(.warm))
                .disabled(sending || !InteractionAnswerParams.isComplete(item, picks: picks, texts: texts))
            }
        }
    }

    private func choice(_ option: PhoneOptionItem, in question: PhoneQuestionItem) -> some View {
        let picked = isPicked(option.label, in: question)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            toggle(option.label, in: question)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: picked
                    ? (question.multiSelect ? "checkmark.square.fill" : "largecircle.fill.circle")
                    : (question.multiSelect ? "square" : "circle"))
                    .foregroundStyle(picked ? Neon.peach : Neon.lilac)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.label).font(.body.weight(.semibold))
                    if let description = option.description, !description.isEmpty {
                        Text(description).font(.caption).foregroundStyle(.secondary)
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
        .disabled(!session.canAnswer)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func textBinding(_ question: PhoneQuestionItem) -> Binding<String> {
        Binding(
            get: { texts[question.question] ?? "" },
            set: { texts[question.question] = String($0.prefix(InteractionAnswerParams.maxText)) }
        )
    }

    private func isPicked(_ label: String, in question: PhoneQuestionItem) -> Bool {
        picks[question.question]?.contains(label) == true
    }

    private func toggle(_ label: String, in question: PhoneQuestionItem) {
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
                    .background(Neon.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
