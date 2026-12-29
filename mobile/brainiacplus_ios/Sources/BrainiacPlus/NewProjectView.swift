// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// «Nuovo progetto»: si sceglie cosa creare, si risponde a due domande e il
/// computer lo crea. Lo stesso percorso del computer e del telefono Android;
/// foto e video da qui non si mandano ancora.
struct NewProjectView: View {
    let session: SessionClient

    @Environment(Router.self) private var router
    @State private var text = ""
    /// Lo scaffale scelto; nil = tutti.
    @State private var shelf: String?
    @State private var locked: PhoneOutcome?

    var body: some View {
        Page(title: CreationCopy.question, subtitle: CreationCopy.how) {
            LinkCard(session: session)
            if let gallery = session.gallery {
                field(gallery)
                if searching {
                    let found = gallery.matching(text)
                    if found.isEmpty {
                        Hint(text: CreationCopy.noMatch)
                        shelves(gallery.shelves)
                    } else {
                        OutcomeGrid(outcomes: found, session: session, open: open)
                    }
                } else {
                    chips(gallery)
                    shelves(gallery.shelves.filter { shelf == nil || $0.id == shelf })
                }
            } else if let failure = session.galleryFailure {
                Warning(text: failure)
                Button("Riprova") { Task { await session.refreshGallery() } }.buttonStyle(.neon(.quiet))
            } else if session.isOpen {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
            }
        }
        .modifier(LockedOutcome(locked: $locked, session: session, open: open))
        // Il permesso si accende e si spegne dal computer: si rilegge.
        .task(id: session.isOpen) { await session.refreshGallery() }
    }

    private var searching: Bool { ChatCompose.cleaned(text) != nil }

    /// Una frase scritta per cercare è già la risposta alla prima domanda;
    /// una parola sola («logo») no.
    private var aboutFromSearch: String {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return said.split(separator: " ").count >= 3 ? said : ""
    }

    private func open(_ outcome: PhoneOutcome) {
        router.open(.idea(outcome, about: aboutFromSearch))
    }

    // MARK: - Galleria

    private func field(_ gallery: PhoneProjectGallery) -> some View {
        let best = gallery.matching(text).first
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        return HStack(spacing: 8) {
            TextField(CreationCopy.example(CreationCopy.searchPrompt.lowercased()), text: $text)
                .font(.title3)
                .submitLabel(.go)
                .onSubmit { if let best { choose(best, gallery) } }
                .padding(.leading, 12)
                .frame(minHeight: 48)
            if searching {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancella")
            }
            Button { if let best { choose(best, gallery) } } label: {
                Image(systemName: "arrow.right")
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background { RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Neon.send) }
            }
            .buttonStyle(.plain)
            .opacity(best == nil ? 0.45 : 1)
            .disabled(best == nil)
            .accessibilityLabel(best.map { "Crea: \($0.label)" } ?? "Avanti")
        }
        .padding(8)
        .background(Neon.night.opacity(0.72), in: shape)
        .overlay { shape.strokeBorder(Neon.violet.opacity(0.8), lineWidth: 1).allowsHitTesting(false) }
    }

    private func choose(_ outcome: PhoneOutcome, _ gallery: PhoneProjectGallery) {
        if gallery.isLocked(outcome) { locked = outcome } else { open(outcome) }
    }

    private func chips(_ gallery: PhoneProjectGallery) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ChoiceChip(title: "Tutto", selected: shelf == nil) { shelf = nil }
                ForEach(gallery.shelves) { item in
                    ChoiceChip(title: item.label, selected: shelf == item.id) { shelf = item.id }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }

    private func shelves(_ shelves: [PhoneOutcomeShelf]) -> some View {
        ForEach(shelves) { shelf in
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow(text: shelf.label).accessibilityAddTraits(.isHeader)
                OutcomeGrid(outcomes: shelf.outcomes, session: session, open: open)
            }
            .padding(.top, 6)
        }
    }
}

/// Le schede di quello che si può creare. Quelle per cui manca il permesso
/// del computer hanno il lucchetto e lo spiegano.
struct OutcomeGrid: View {
    let outcomes: [PhoneOutcome]
    let session: SessionClient
    let open: (PhoneOutcome) -> Void

    @Environment(\.horizontalSizeClass) private var width
    @State private var locked: PhoneOutcome?

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: width == .compact ? 156 : 210), spacing: 14, alignment: .top)],
            spacing: 14
        ) {
            ForEach(outcomes) { outcome in
                let isLocked = session.gallery?.isLocked(outcome) == true
                Button {
                    if isLocked { locked = outcome } else { open(outcome) }
                } label: {
                    OutcomeTile(outcome: outcome, locked: isLocked)
                }
                .buttonStyle(.plain)
                .accessibilityHint(isLocked ? CreationCopy.lockedTitle : "")
            }
        }
        .modifier(LockedOutcome(locked: $locked, session: session, open: open))
    }
}

/// Una scheda della galleria.
private struct OutcomeTile: View {
    let outcome: PhoneOutcome
    let locked: Bool

    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Cover(art: outcome.id)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .opacity(locked ? 0.55 : 1)
                .overlay(alignment: .topTrailing) {
                    if locked {
                        Image(systemName: "lock.fill")
                            .font(.footnote.weight(.bold))
                            .frame(width: 30, height: 30)
                            .background(Neon.night.opacity(0.8), in: Circle())
                            .padding(8)
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(outcome.label).font(.headline)
                Text(outcome.blurb)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    // Schede alte uguali, qualunque sia la frase.
                    .lineLimit(width == .compact ? 3 : 2, reservesSpace: true)
            }
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            .padding(14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 13)
        .clipShape(shape)
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }
}

/// Il permesso che manca, e «L'ho acceso, riprova»: si richiede al computer,
/// e se è vero si entra.
private struct LockedOutcome: ViewModifier {
    @Binding var locked: PhoneOutcome?
    let session: SessionClient
    let open: (PhoneOutcome) -> Void

    /// Il permesso è stato riletto dal computer ed è ancora spento.
    @State private var stillLocked = false

    func body(content: Content) -> some View {
        content.alert(
            CreationCopy.lockedTitle,
            isPresented: Binding(get: { locked != nil }, set: { if !$0 { locked = nil } }),
            presenting: locked
        ) { outcome in
            Button(CreationCopy.lockedRetry) { retry(outcome) }
            Button("Chiudi", role: .cancel) { stillLocked = false }
        } message: { outcome in
            Text(stillLocked ? CreationCopy.stillLocked : CreationCopy.locked(outcome))
        }
    }

    private func retry(_ outcome: PhoneOutcome) {
        Task {
            await session.refreshGallery()
            guard let gallery = session.gallery else { return }
            if gallery.isLocked(outcome) {
                stillLocked = true
                locked = outcome
            } else {
                stillLocked = false
                open(outcome)
            }
        }
    }
}

/// Le due domande, l'attesa e il progetto pronto: una schermata sola, che
/// cambia mentre il computer lavora.
struct NewProjectIdeaView: View {
    let session: SessionClient

    @Environment(Router.self) private var router
    @Environment(\.horizontalSizeClass) private var width
    @State private var idea: PhoneProjectIdea
    @State private var creation: PhoneProjectCreation?
    @State private var work: Task<Void, Never>?
    /// Si sta aprendo la prima chat, con la richiesta scelta.
    @State private var opening = false

    init(outcome: PhoneOutcome, about: String, session: SessionClient) {
        self.session = session
        var idea = PhoneProjectIdea(outcome)
        idea.about = about
        _idea = State(initialValue: idea)
    }

    var body: some View {
        Page(title: idea.outcome.label, actions: actions, column: 860, locked: isUnderWay) {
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
        .safeAreaInset(edge: .bottom) { bottom }
        .onDisappear { work?.cancel() }
    }

    /// Il computer lavora o ha finito: indietro non c'è più niente da
    /// cambiare, si chiude.
    private var isUnderWay: Bool {
        switch creation {
        case .running?, .done?: return true
        case .failed?, nil: return false
        }
    }

    private var actions: [PageAction] {
        isUnderWay ? [PageAction(title: "Chiudi", symbol: "xmark") { router.replace(with: []) }] : []
    }

    /// Il pulsante che manda avanti, sempre sotto il pollice.
    @ViewBuilder private var bottom: some View {
        switch creation {
        case .running?:
            EmptyView()
        case .done(let project)?:
            forward(CreationCopy.open, "arrow.right") { router.replace(with: [.project(item(project))]) }
        case .failed?, nil:
            forward(CreationCopy.create, "sparkles", action: create).disabled(!session.isOpen)
        }
    }

    private func forward(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: symbol) }
            .buttonStyle(.neon(.warm, .large, wide: true))
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .readableColumn(520)
            .overNight()
    }

    // MARK: - Due domande

    @ViewBuilder private func form(failure: String?) -> some View {
        if let failure { Warning(text: failure) }
        hero
        GlassSection(title: idea.outcome.files ? CreationCopy.about : CreationCopy.aboutApp, symbol: idea.outcome.symbol) {
            TextField(
                idea.outcome.files ? CreationCopy.about : CreationCopy.aboutApp,
                text: $idea.about,
                prompt: idea.outcome.hint.isEmpty ? nil : Text(CreationCopy.example(idea.outcome.hint)),
                axis: .vertical
            )
            .lineLimit(3...8)
            .fieldGlass()
        }
        if !idea.outcome.choices.isEmpty {
            GlassSection(title: "Come lo vuoi", symbol: "slider.horizontal.3") {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(idea.outcome.choices) { choice in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(choice.label).font(.subheadline).foregroundStyle(.secondary)
                            Flow(spacing: 8) {
                                ForEach(choice.options) { option in
                                    ChoiceChip(
                                        title: option.label, selected: idea.option(of: choice) == option.id
                                    ) { idea.picked[choice.id] = option.id }
                                }
                            }
                        }
                    }
                }
            }
        }
        GlassSection(title: CreationCopy.name, symbol: "textformat") {
            TextField(CreationCopy.name, text: $idea.name, prompt: Text(CreationCopy.nameHint))
                .submitLabel(.done)
                .fieldGlass()
            if !idea.outcome.files {
                GlassDivider()
                Toggle(isOn: $idea.start) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(CreationCopy.start).font(.body.weight(.semibold))
                        Text(CreationCopy.startHint).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .tint(Neon.coral)
            }
        }
    }

    /// Quello che si sta per creare: il disegno e, dove c'è posto, cos'è.
    private var hero: some View {
        Group {
            if width == .compact {
                Cover(art: idea.outcome.id, whole: true).frame(height: 170)
            } else {
                HStack(spacing: 0) {
                    Cover(art: idea.outcome.id, whole: true).frame(width: 300)
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow(text: CreationCopy.title)
                        Text(idea.outcome.label).font(.title.weight(.heavy))
                        Text(idea.outcome.blurb).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 188)
            }
        }
        .glass()
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
        VStack(spacing: 18) {
            Lei(pose: .thinking, height: 300)
            Text(CreationCopy.making).font(.title2.weight(.heavy)).multilineTextAlignment(.center)
            if let progress {
                Bar(value: progress, height: 8).frame(maxWidth: 420)
            } else {
                ProgressView()
            }
            Text(waiting ? CreationCopy.waiting : (step ?? ""))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if waiting, case .failed(_, retrying: false) = session.state {
                Button("Riprova") { session.retry() }.buttonStyle(.neon(.violet))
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
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    // MARK: - Pronto

    @ViewBuilder private func made(_ project: PhoneMadeProject) -> some View {
        VStack(spacing: 0) {
            Cover(art: idea.outcome.id, whole: true).frame(height: 220)
            VStack(spacing: 8) {
                Label(CreationCopy.onComputer(project.name), systemImage: "checkmark.circle.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.title2.weight(.heavy))
                    .multilineTextAlignment(.center)
                if project.agentStarted {
                    Text(CreationCopy.agentStarted).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .glass()
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        if !project.agentStarted && !idea.outcome.requests.isEmpty {
            GlassSection(title: CreationCopy.whatNow, symbol: "sparkles") {
                VStack(spacing: 10) {
                    ForEach(idea.outcome.requests.prefix(3), id: \.self) { request in
                        Button { ask(request, in: project) } label: {
                            HStack(spacing: 12) {
                                Text(request).multilineTextAlignment(.leading)
                                Spacer(minLength: 8)
                                Image(systemName: "arrow.right").foregroundStyle(Neon.peach)
                            }
                            .padding(14)
                            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .disabled(opening)
            }
        }
        if idea.outcome.files { Hint(text: CreationCopy.materials(project.name)) }
    }

    /// Il progetto come lo dice l'elenco, che è già stato riletto.
    private func item(_ made: PhoneMadeProject) -> PhoneProjectItem {
        session.projects.first { $0.path == made.path }
            ?? PhoneProjectItem(path: made.path, name: made.name, kind: "", description: nil, outcome: idea.outcome.id)
    }

    /// La prima chat del progetto, con la richiesta già mandata.
    private func ask(_ request: String, in made: PhoneMadeProject) {
        guard !opening else { return }
        opening = true
        Task {
            defer { opening = false }
            guard let chat = await session.newChat(in: made.path) else { return }
            _ = await session.send(chat, text: request)
            router.replace(with: [.project(item(made)), .chat(OpenedChat(ref: chat, title: made.name))])
        }
    }
}
#endif
