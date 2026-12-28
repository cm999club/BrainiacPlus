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
                    InteractionCard(item: item, session: session)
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
#endif
