// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// La scheda «Computer»: cosa fa il PC adesso, le domande del Core che
/// aspettano una risposta, i progetti. Come la Home e i Progetti del
/// telefono Android, in sola lettura salvo le risposte alle domande; le
/// approvazioni restano sul computer.
struct ComputerView: View {
    @Bindable var session: SessionClient

    var body: some View {
        NavigationStack {
            List {
                connectionSection
                if let status = session.status {
                    statusSection(status)
                    if !status.agents.isEmpty { agentsSection(status.agents) }
                    if !status.errors.isEmpty { errorsSection(status.errors) }
                }
                if !session.interactions.isEmpty { questionsSection }
                if !session.projects.isEmpty { projectsSection }
            }
            .navigationTitle("Computer")
            .refreshable { await session.refresh() }
            .alert(
                "Il computer ha detto no",
                isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } })
            ) {
                Button("OK", role: .cancel) { session.notice = nil }
            } message: {
                Text(session.notice ?? "")
            }
        }
        .onAppear { session.start() }
        .onDisappear { session.stop() }
    }

    // MARK: - Sezioni

    @ViewBuilder private var connectionSection: some View {
        switch session.state {
        case .open:
            EmptyView()
        case .idle:
            Section { ProgressView() }
        case .connecting(let toward):
            Section { Label("Mi collego \(toward)…", systemImage: "antenna.radiowaves.left.and.right") }
        case .failed(let reason, let retrying):
            Section {
                Text(reason)
                if !retrying {
                    Button("Riprova") {
                        session.stop()
                        session.start()
                    }
                }
            }
        }
    }

    private func statusSection(_ status: PhoneStatusItem) -> some View {
        Section("Adesso") {
            Label(ComputerCopy.core(status), systemImage: status.busy ? "sparkles" : "moon.zzz")
            if let engine = ComputerCopy.engine(status.engine) {
                Label(engine, systemImage: "cpu")
            }
            if let machine = ComputerCopy.machine(status) {
                Label(machine, systemImage: "gauge.with.dots.needle.50percent")
            }
            ForEach(Array(status.services.enumerated()), id: \.offset) { _, service in
                Label(service.name, systemImage: service.up == true ? "checkmark.circle" : "xmark.circle")
                    .foregroundStyle(service.up == true ? Color.primary : Color.secondary)
            }
        }
    }

    private func agentsSection(_ agents: [PhoneAgentItem]) -> some View {
        Section("Agenti") {
            ForEach(agents, id: \.id) { agent in
                VStack(alignment: .leading, spacing: 4) {
                    Text(agent.prompt.isEmpty ? "Compito" : agent.prompt).lineLimit(2)
                    Text(agentLine(agent)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func agentLine(_ agent: PhoneAgentItem) -> String {
        var parts = [ComputerCopy.agentStatus(agent.status)]
        if let name = ComputerCopy.projectName(agent.project) { parts.append(name) }
        if agent.steps > 0 { parts.append("\(agent.steps) passi") }
        return parts.joined(separator: " · ")
    }

    private func errorsSection(_ errors: [PhoneErrorItem]) -> some View {
        Section("Errori recenti") {
            ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                VStack(alignment: .leading, spacing: 4) {
                    Text(error.text).lineLimit(3)
                    if !error.where_.isEmpty {
                        Text(error.where_).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var questionsSection: some View {
        Section {
            ForEach(session.interactions, id: \.id) { item in
                if item.answerable {
                    QuestionCard(item: item, session: session)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                        Text(ComputerCopy.approvalOnComputer).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Aspettano te")
        }
    }

    private var projectsSection: some View {
        Section("Progetti") {
            ForEach(session.projects, id: \.path) { project in
                NavigationLink {
                    ProjectHubView(project: project, session: session)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(project.name)
                        if let description = project.description, !description.isEmpty {
                            Text(description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
            }
        }
    }
}

/// Una domanda del Core: si sceglie fra le opzioni e si invia. Il testo
/// libero («Altro…») resta sul computer, come le approvazioni.
private struct QuestionCard: View {
    let item: PhoneInteractionItem
    let session: SessionClient

    @State private var picks: [String: [String]] = [:]
    @State private var sending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(item.title).font(.headline)
            ForEach(item.questions, id: \.question) { question in
                VStack(alignment: .leading, spacing: 6) {
                    Text(question.question)
                    ForEach(question.options, id: \.label) { option in
                        Button {
                            toggle(option.label, in: question)
                        } label: {
                            HStack {
                                Image(systemName: isPicked(option.label, in: question)
                                    ? (question.multiSelect ? "checkmark.square.fill" : "largecircle.fill.circle")
                                    : (question.multiSelect ? "square" : "circle"))
                                VStack(alignment: .leading) {
                                    Text(option.label)
                                    if let description = option.description, !description.isEmpty {
                                        Text(description).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Button(sending ? "Invio…" : "Rispondi") {
                sending = true
                Task {
                    _ = await session.answer(item, picks: picks)
                    sending = false
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(sending || !InteractionAnswerParams.isComplete(item, picks: picks))
        }
        .padding(.vertical, 4)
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

/// L'Hub di un progetto, in sola lettura: app creative, cartelle, file
/// recenti, skill, modifiche non salvate.
private struct ProjectHubView: View {
    let project: PhoneProjectItem
    let session: SessionClient

    @State private var overview: PhoneProjectOverview?
    @State private var loaded = false

    var body: some View {
        List {
            if let overview {
                if let description = overview.description, !description.isEmpty {
                    Section { Text(description) }
                }
                Section("Riepilogo") {
                    if !overview.kind.isEmpty { LabeledContent("Tipo", value: overview.kind) }
                    LabeledContent("Skill", value: "\(overview.skills)")
                    if let changes = overview.gitChanges {
                        LabeledContent("Modifiche non salvate", value: "\(changes)")
                    }
                    if !overview.apps.isEmpty {
                        LabeledContent("App creative", value: overview.apps.joined(separator: ", "))
                    }
                }
                if !overview.folders.isEmpty {
                    Section("Cartelle") {
                        ForEach(overview.folders, id: \.name) { folder in
                            LabeledContent(folder.name, value: "\(folder.files) file")
                        }
                    }
                }
                if !overview.recent.isEmpty {
                    Section("File recenti") {
                        ForEach(overview.recent, id: \.path) { file in
                            VStack(alignment: .leading) {
                                Text(file.name)
                                Text(file.path).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } else if loaded {
                Text("Il computer non ha mandato il riepilogo di questo progetto.")
            } else {
                ProgressView()
            }
        }
        .navigationTitle(project.name)
        .task {
            overview = await session.overview(of: project)
            loaded = true
        }
    }
}
#endif
