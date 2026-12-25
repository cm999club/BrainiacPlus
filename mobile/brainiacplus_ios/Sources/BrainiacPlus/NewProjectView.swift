// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// Cosa fare quando «Nuovo progetto» si chiude: aprire il progetto, o la sua
/// prima chat con [request] già mandata.
struct ProjectToOpen: Equatable {
    let project: PhoneMadeProject
    let request: String?
}

/// «Nuovo progetto»: si sceglie cosa creare, si risponde a due domande e il
/// computer lo crea. Lo stesso percorso del computer e del telefono Android;
/// foto e video da qui non si mandano ancora.
struct NewProjectView: View {
    let session: SessionClient
    let onOpen: (ProjectToOpen) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var chosen: PhoneOutcome?
    @State private var locked: PhoneOutcome?
    /// Il permesso è stato riletto dal computer ed è ancora spento.
    @State private var stillLocked = false

    init(session: SessionClient, onOpen: @escaping (ProjectToOpen) -> Void) {
        self.session = session
        self.onOpen = onOpen
        #if DEBUG
        _chosen = State(initialValue: session.demoOutcome)
        #endif
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(CreationCopy.question)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Chiudi") { dismiss() }
                    }
                }
                .navigationDestination(item: $chosen) { outcome in
                    NewProjectIdeaView(outcome: outcome, about: aboutFromSearch, session: session) { open in
                        if let open { onOpen(open) }
                        dismiss()
                    }
                }
        }
        .alert(
            CreationCopy.lockedTitle,
            isPresented: Binding(get: { locked != nil }, set: { if !$0 { locked = nil } }),
            presenting: locked
        ) { outcome in
            Button(CreationCopy.lockedRetry) { retry(outcome) }
            Button("Chiudi", role: .cancel) {}
        } message: { outcome in
            Text(stillLocked ? CreationCopy.stillLocked : CreationCopy.locked(outcome))
        }
        .task { await session.refreshGallery() }
        .onAppear { session.attach() }
        .onDisappear { session.detach() }
    }

    /// Una frase scritta per cercare è già la risposta alla prima domanda;
    /// una parola sola («logo») no.
    private var aboutFromSearch: String {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return said.split(separator: " ").count >= 3 ? said : ""
    }

    // MARK: - Galleria

    @ViewBuilder private var content: some View {
        if let gallery = session.gallery {
            shelves(gallery)
        } else if let failure = session.galleryFailure {
            ContentUnavailableView {
                Label(CreationCopy.title, systemImage: "desktopcomputer.trianglebadge.exclamationmark")
            } description: {
                Text(failure)
            } actions: {
                Button("Riprova") { Task { await session.refreshGallery() } }
            }
        } else if session.state == .open {
            ProgressView()
        } else {
            List { SessionStateSection(session: session) }
        }
    }

    private func shelves(_ gallery: PhoneProjectGallery) -> some View {
        let searching = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let found = gallery.matching(text)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if !found.isEmpty {
                    grid(found, gallery)
                } else {
                    if searching {
                        Text(CreationCopy.noMatch).font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(gallery.shelves) { shelf in
                        Text(shelf.label)
                            .font(.title3.bold())
                            .accessibilityAddTraits(.isHeader)
                            .padding(.top, 8)
                        grid(shelf.outcomes, gallery)
                    }
                }
            }
            .padding()
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .scrollDismissesKeyboard(.interactively)
        .searchable(
            text: $text,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: CreationCopy.searchPrompt
        )
    }

    private func grid(_ outcomes: [PhoneOutcome], _ gallery: PhoneProjectGallery) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            ForEach(outcomes) { outcome in
                let isLocked = gallery.isLocked(outcome)
                Button {
                    if isLocked {
                        stillLocked = false
                        locked = outcome
                    } else {
                        chosen = outcome
                    }
                } label: {
                    OutcomeTile(outcome: outcome, locked: isLocked)
                }
                .buttonStyle(.plain)
                .accessibilityHint(isLocked ? CreationCopy.lockedTitle : "")
            }
        }
    }

    /// «L'ho acceso, riprova»: si richiede al computer, e se è vero si entra.
    private func retry(_ outcome: PhoneOutcome) {
        Task {
            await session.refreshGallery()
            guard let gallery = session.gallery else { return }
            if gallery.isLocked(outcome) {
                stillLocked = true
                locked = outcome
            } else {
                chosen = outcome
            }
        }
    }
}

/// Una scheda della galleria.
private struct OutcomeTile: View {
    let outcome: PhoneOutcome
    let locked: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                OutcomeSymbol(name: outcome.symbol, size: 44)
                Spacer()
                if locked {
                    Image(systemName: "lock.fill").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Text(outcome.label).font(.headline).multilineTextAlignment(.leading)
            Text(outcome.blurb)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }
}

/// Il disegno di cosa si crea, nel suo quadrato colorato: nella galleria e
/// accanto ai progetti.
struct OutcomeSymbol: View {
    let name: String
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: name)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.tint)
            .frame(width: size, height: size)
            .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

/// Le due domande, l'attesa e il progetto pronto: una schermata sola, che
/// cambia mentre il computer lavora.
private struct NewProjectIdeaView: View {
    let session: SessionClient
    /// Si chiude «Nuovo progetto»: con cosa aprire, o nil per tornare
    /// all'elenco.
    let onClose: (ProjectToOpen?) -> Void

    @State private var idea: PhoneProjectIdea
    @State private var creation: PhoneProjectCreation?
    @State private var work: Task<Void, Never>?

    init(
        outcome: PhoneOutcome, about: String, session: SessionClient,
        onClose: @escaping (ProjectToOpen?) -> Void
    ) {
        self.session = session
        self.onClose = onClose
        var idea = PhoneProjectIdea(outcome)
        idea.about = about
        _idea = State(initialValue: idea)
    }

    var body: some View {
        Group {
            switch creation {
            case .running(let progress, let step, let waiting)?:
                making(progress: progress, step: step, waiting: waiting)
            case .done(let project)?:
                made(project)
            case .failed(let reason)?:
                form(failure: reason ?? CreationCopy.lost)
            case nil:
                form(failure: nil)
            }
        }
        .navigationTitle(idea.outcome.label)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isUnderWay)
        .toolbar {
            if isUnderWay {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Chiudi") { onClose(nil) }
                }
            }
        }
        .onDisappear { work?.cancel() }
    }

    /// Il computer lavora o ha finito: indietro non c'è più niente da
    /// cambiare.
    private var isUnderWay: Bool {
        switch creation {
        case .running?, .done?: return true
        case .failed?, nil: return false
        }
    }

    // MARK: - Due domande

    private func form(failure: String?) -> some View {
        Form {
            if let failure {
                Section {
                    Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            Section {
                TextField(
                    idea.outcome.files ? CreationCopy.about : CreationCopy.aboutApp,
                    text: $idea.about,
                    prompt: idea.outcome.hint.isEmpty ? nil : Text(CreationCopy.example(idea.outcome.hint)),
                    axis: .vertical
                )
                .lineLimit(3...8)
            } header: {
                Text(idea.outcome.files ? CreationCopy.about : CreationCopy.aboutApp)
            }
            if !idea.outcome.choices.isEmpty {
                Section {
                    ForEach(idea.outcome.choices) { choice in
                        Picker(choice.label, selection: selection(of: choice)) {
                            ForEach(choice.options) { Text($0.label).tag($0.id) }
                        }
                    }
                }
            }
            if !idea.outcome.files {
                Section {
                    Toggle(CreationCopy.start, isOn: $idea.start)
                } footer: {
                    Text(CreationCopy.startHint)
                }
            }
            Section {
                TextField(CreationCopy.name, text: $idea.name)
                    .submitLabel(.done)
            } footer: {
                Text(CreationCopy.nameHint)
            }
        }
        .safeAreaInset(edge: .bottom) {
            BottomButton(title: CreationCopy.create, systemImage: "sparkles", action: create)
                .disabled(session.state != .open)
        }
    }

    private func selection(of choice: PhoneOutcomeChoice) -> Binding<String> {
        Binding(get: { idea.option(of: choice) }, set: { idea.picked[choice.id] = $0 })
    }

    private func create() {
        guard !isUnderWay else { return }
        creation = .begun
        work = Task {
            await session.create(idea) { creation = $0 }
        }
    }

    // MARK: - Attesa

    private func making(progress: Double?, step: String?, waiting: Bool) -> some View {
        VStack(spacing: 16) {
            OutcomeSymbol(name: idea.outcome.symbol, size: 96)
            Text(CreationCopy.making).font(.title2.bold()).multilineTextAlignment(.center)
            if let progress {
                ProgressView(value: progress)
            } else {
                ProgressView()
            }
            Text(waiting ? CreationCopy.waiting : (step ?? ""))
                .multilineTextAlignment(.center)
            if waiting, case .failed(_, retrying: false) = session.state {
                Button("Riprova") { session.retry() }.buttonStyle(.bordered)
            }
            // Una cartella di file è pronta in un attimo: solo il codice dà
            // il tempo di andarsene.
            if !idea.outcome.files {
                Text(CreationCopy.canLeave)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .readableColumn(480)
        .frame(maxHeight: .infinity)
    }

    // MARK: - Pronto

    private func made(_ project: PhoneMadeProject) -> some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                    Text(CreationCopy.onComputer(project.name))
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    if project.agentStarted {
                        Text(CreationCopy.agentStarted).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            if !project.agentStarted && !idea.outcome.requests.isEmpty {
                Section(CreationCopy.whatNow) {
                    ForEach(idea.outcome.requests.prefix(3), id: \.self) { request in
                        Button {
                            onClose(ProjectToOpen(project: project, request: request))
                        } label: {
                            Label(request, systemImage: "sparkles").multilineTextAlignment(.leading)
                        }
                    }
                }
            }
            if idea.outcome.files {
                Section { Text(CreationCopy.materials(project.name)).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            BottomButton(title: CreationCopy.open, systemImage: "arrow.right") {
                onClose(ProjectToOpen(project: project, request: nil))
            }
        }
    }
}

/// Il pulsante che manda avanti, sempre sotto il pollice.
private struct BottomButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage).frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .readableColumn(480)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
#endif
