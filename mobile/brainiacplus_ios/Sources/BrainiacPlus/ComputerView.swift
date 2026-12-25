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

    @State private var creating = false
    /// Da aprire appena il foglio di «Nuovo progetto» si è chiuso.
    @State private var toOpen: ProjectToOpen?
    @State private var openedProject: PhoneProjectItem?
    @State private var openedChat: OpenedChat?

    init(session: SessionClient) {
        self.session = session
        #if DEBUG
        _creating = State(initialValue: session.demoNewProject)
        #endif
    }

    var body: some View {
        NavigationStack {
            List {
                SessionStateSection(session: session)
                if let status = session.status {
                    statusSection(status)
                    if !status.agents.isEmpty { agentsSection(status.agents) }
                    if !status.errors.isEmpty { errorsSection(status.errors) }
                }
                if !session.interactions.isEmpty { questionsSection }
                if session.state == .open { chatSection }
                if session.state == .open || !session.projects.isEmpty { projectsSection }
            }
            .navigationTitle("Computer")
            .toolbar {
                if session.state == .open {
                    ToolbarItem(placement: .primaryAction) {
                        Button { creating = true } label: {
                            Label(CreationCopy.title, systemImage: "plus")
                        }
                    }
                }
            }
            .navigationDestination(item: $openedProject) { ProjectHubView(project: $0, session: session) }
            .navigationDestination(item: $openedChat) { ChatView(chat: $0.ref, title: $0.title, session: session) }
            .refreshable { await session.refresh() }
            .sessionNotice(session)
        }
        .sheet(isPresented: $creating, onDismiss: openCreated) {
            NewProjectView(session: session) { toOpen = $0 }
        }
        .onAppear { session.attach() }
        .onDisappear { session.detach() }
    }

    /// Il progetto appena creato: il suo Hub, o la sua prima chat con la
    /// richiesta scelta già mandata.
    private func openCreated() {
        guard let open = toOpen else { return }
        toOpen = nil
        let made = open.project
        guard let request = open.request else {
            openedProject = session.projects.first { $0.path == made.path }
                ?? PhoneProjectItem(path: made.path, name: made.name, kind: "", description: nil)
            return
        }
        Task {
            guard let chat = await session.newChat(in: made.path) else { return }
            _ = await session.send(chat, text: request)
            openedChat = OpenedChat(ref: chat, title: made.name)
        }
    }

    // MARK: - Sezioni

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
                } else if item.phoneDecides {
                    DecisionCard(item: item, session: session)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                        Text(ComputerCopy.approvalOnComputer).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Aspettano te")
        } footer: {
            if !session.canAnswer {
                Text(ComputerCopy.readOnlyAnswers)
            }
        }
    }

    /// La chat che il computer mostra adesso e le chat libere; quelle dei
    /// progetti stanno nell'Hub di ciascuno.
    private var chatSection: some View {
        Section("Chat") {
            if let open = session.focus?.chat {
                NavigationLink {
                    ChatView(chat: open, title: chatTitle(open), session: session)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(ComputerCopy.chatOnComputer, systemImage: "desktopcomputer")
                        Text(ComputerCopy.projectName(open.project) ?? ChatCopy.freeChat)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            NavigationLink {
                ChatsListView(project: nil, title: ChatCopy.freeChat, session: session)
            } label: {
                Label(ComputerCopy.freeChats, systemImage: "bubble.left.and.bubble.right")
            }
        }
    }

    private func chatTitle(_ chat: PhoneChatRef) -> String {
        ComputerCopy.projectName(chat.project) ?? ChatCopy.freeChat
    }

    private var projectsSection: some View {
        Section("Progetti") {
            if session.state == .open {
                Button { creating = true } label: {
                    Label(CreationCopy.title, systemImage: "plus.circle.fill")
                }
            }
            ForEach(session.projects, id: \.path) { project in
                NavigationLink {
                    ProjectHubView(project: project, session: session)
                } label: {
                    ProjectRow(project: project, gallery: session.gallery)
                }
            }
        }
    }
}

/// Un progetto del computer: il disegno di cosa si sta creando, il nome e di
/// cosa parla.
private struct ProjectRow: View {
    let project: PhoneProjectItem
    let gallery: PhoneProjectGallery?

    var body: some View {
        HStack(spacing: 12) {
            OutcomeSymbol(name: gallery?.outcome(project.outcome)?.symbol ?? "folder")
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                if let line = CreationCopy.line(project, in: gallery) {
                    Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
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
                        .disabled(!session.canAnswer)
                    }
                    if question.allowText {
                        TextField(ComputerCopy.otherAnswer, text: textBinding(question), axis: .vertical)
                            .lineLimit(1...4)
                            .textFieldStyle(.roundedBorder)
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
                .buttonStyle(.borderedProminent)
                .disabled(sending || !InteractionAnswerParams.isComplete(item, picks: picks, texts: texts))
            }
        }
        .padding(.vertical, 4)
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
        VStack(alignment: .leading, spacing: 10) {
            Text(item.title).font(.headline)
            if let detail = item.detail, !detail.isEmpty {
                Text(detail)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            }
            if session.canAnswer {
                HStack {
                    Button("Invia") { decide(true) }
                        .buttonStyle(.borderedProminent)
                    Button("Non inviare", role: .destructive) { decide(false) }
                        .buttonStyle(.bordered)
                }
                .disabled(sending)
            }
        }
        .padding(.vertical, 4)
    }

    private func decide(_ approve: Bool) {
        sending = true
        Task {
            _ = await session.decide(item, approve: approve)
            sending = false
        }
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
            Section {
                NavigationLink {
                    ChatsListView(project: project.path, title: project.name, session: session)
                } label: {
                    Label(ComputerCopy.projectChats, systemImage: "bubble.left.and.bubble.right")
                }
            }
            if let overview {
                if let description = overview.description, !description.isEmpty {
                    Section { Text(description) }
                }
                Section("Riepilogo") {
                    if let kind = session.gallery?.outcome(project.outcome)?.label ?? named(overview.kind) {
                        LabeledContent("Tipo", value: kind)
                    }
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

    private func named(_ kind: String) -> String? { kind.isEmpty ? nil : kind }
}
#endif
