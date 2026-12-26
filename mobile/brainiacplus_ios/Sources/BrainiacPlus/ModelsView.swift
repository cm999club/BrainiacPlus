// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// La sezione «Modelli»: i motori AI del computer e i modelli di Ollama, con
/// le azioni della scheda Motore (accendere, cambiare modello, scaricare,
/// caricare in memoria, eliminare). Lavora il computer; qui si guarda e si
/// chiede. Su iPad c'è anche la pagina dei modelli che girano qui dentro.
struct ModelsView: View {
    @Bindable var session: SessionClient
    let tablet: TabletChat

    @State private var place: Brain
    /// Un'azione che interromperebbe del lavoro, col motivo del computer.
    @State private var interrupting: Interruption?
    @State private var deleting: PhoneInstalledModel?
    @State private var wanted = ""

    private struct Interruption {
        let action: PhoneModelAction
        let reason: String
    }

    init(session: SessionClient, tablet: TabletChat) {
        self.session = session
        self.tablet = tablet
        // Senza un computer, i modelli di cui parlare sono quelli di qui.
        _place = State(initialValue: Router.hasTabletBrain && !session.isLinked ? .tablet : .computer)
    }

    var body: some View {
        Page(
            title: AppSection.models.title,
            subtitle: place == .tablet ? "Quelli che girano dentro l'iPad" : session.models.flatMap(ModelsCopy.machine),
            refresh: { await session.refreshModels() }
        ) {
            if Router.hasTabletBrain {
                GlassPicker(options: [(Brain.computer, "Computer"), (.tablet, "Questo iPad")], selection: $place)
                    .frame(maxWidth: 280)
            }
        } content: {
            if place == .tablet {
                TabletModelCards(chat: tablet)
            } else {
                LinkCard(session: session)
                if let state = session.models {
                    notes(state)
                    Columns(from: 820, share: 0.46) {
                        engines(state)
                        byName(state)
                    } trailing: {
                        installed(state)
                        suggestions(state)
                    }
                } else if let failure = session.modelsFailure {
                    Warning(text: failure)
                } else if session.isOpen {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30)
                }
            }
        }
        .task { await poll() }
        .confirmationDialog(
            "Interrompere il lavoro in corso?",
            isPresented: Binding(get: { interrupting != nil }, set: { if !$0 { interrupting = nil } }),
            titleVisibility: .visible,
            presenting: interrupting
        ) { item in
            Button("Continua lo stesso", role: .destructive) { ask(item.action, force: true) }
            Button("Annulla", role: .cancel) {}
        } message: { item in
            Text(item.reason)
        }
        .alert(
            "Eliminare il modello?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { model in
            Button("Elimina", role: .destructive) { ask(.delete(model.name)) }
            Button("Annulla", role: .cancel) {}
        } message: { model in
            Text(ModelsCopy.deleteMessage(model))
        }
    }

    /// Più spesso mentre qualcosa si muove (uno scaricamento, un motore che
    /// si accende), altrimenti al passo delle altre schede.
    private func poll() async {
        while !Task.isCancelled {
            if session.isOpen { await session.refreshModels() }
            let moving = session.models?.isMoving == true || session.models == nil
            do {
                try await Task.sleep(for: moving ? .seconds(2) : SessionClient.refreshEvery)
            } catch { return }
        }
    }

    private func ask(_ action: PhoneModelAction, force: Bool = false) {
        Task {
            if case .needsConfirm(let reason) = await session.manage(action, force: force) {
                interrupting = Interruption(action: action, reason: reason)
            }
        }
    }

    // MARK: - Sezioni

    /// Quello che si guarda per primo: il permesso, l'esito, lo scaricamento.
    @ViewBuilder private func notes(_ state: PhoneModelsState) -> some View {
        if !state.canManage { Hint(text: ModelsCopy.readOnly) }
        if let outcome = session.modelsOutcome {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: outcome.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(outcome.ok ? Neon.green : Neon.amber)
                Text(outcome.text.isEmpty ? (outcome.ok ? "Fatto." : "Non è riuscito.") : outcome.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button { session.dismissModelsOutcome() } label: {
                    Image(systemName: "xmark").frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Chiudi")
            }
            .padding(14)
            .glass(radius: 18)
        }
        if let download = state.download { progress(download, state) }
    }

    private func progress(_ download: PhoneModelDownload, _ state: PhoneModelsState) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ModelMark(model: download.model)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Il computer scarica").font(.subheadline).foregroundStyle(.secondary)
                    Text(download.model).font(.headline)
                }
                Spacer(minLength: 8)
                if state.canManage && download.canCancel {
                    Button("Ferma") { ask(.cancelDownload(download.model)) }.buttonStyle(.neon(.danger, .small))
                }
            }
            if let fraction = download.fraction {
                Bar(value: fraction)
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            if !download.line.isEmpty {
                Text(download.line).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(18)
        .glass(stroke: Neon.orange.opacity(0.5))
    }

    private func engines(_ state: PhoneModelsState) -> some View {
        GlassSection(title: "Motori", symbol: "bolt.fill") {
            VStack(spacing: 16) {
                ForEach(state.engines) { engine in
                    if engine.id != state.engines.first?.id { GlassDivider() }
                    EngineRow(engine: engine, canManage: state.canManage) { ask($0) }
                }
            }
        }
    }

    private func installed(_ state: PhoneModelsState) -> some View {
        GlassSection(title: "Modelli sul computer", symbol: "cpu") {
            VStack(alignment: .leading, spacing: 14) {
                if !state.ollamaUp {
                    Hint(text: ModelsCopy.ollamaOff)
                } else if !state.ollamaRead {
                    Hint(text: ModelsCopy.ollamaUnread)
                } else if state.models.isEmpty {
                    Hint(text: ModelsCopy.noModels)
                }
                ForEach(state.models) { model in
                    if model.id != state.models.first?.id { GlassDivider() }
                    InstalledModelRow(model: model, state: state, ask: { ask($0) }, delete: { deleting = model })
                }
                if let blocked = state.ollamaBlocked { Hint(text: blocked) }
            }
        }
    }

    @ViewBuilder private func suggestions(_ state: PhoneModelsState) -> some View {
        if state.ollamaUp && !state.toDownload.isEmpty {
            GlassSection(title: "Consigliati per il tuo computer", symbol: "sparkles") {
                VStack(spacing: 14) {
                    ForEach(state.toDownload) { suggestion in
                        if suggestion.id != state.toDownload.first?.id { GlassDivider() }
                        SuggestionRow(
                            suggestion: suggestion,
                            canDownload: state.canManage && state.download == nil
                        ) { ask(.download(suggestion.name)) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func byName(_ state: PhoneModelsState) -> some View {
        if state.ollamaUp && state.canManage {
            GlassSection(title: "Scarica per nome", symbol: "arrow.down.circle") {
                TextField("Un altro modello, es. qwen3:8b", text: $wanted)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit(downloadWanted)
                    .fieldGlass()
                Button("Scarica", action: downloadWanted)
                    .buttonStyle(.neon(.violet))
                    .disabled(wantedName.isEmpty || state.download != nil)
                Hint(text: ModelsCopy.downloadHint)
            }
        }
    }

    private var wantedName: String { wanted.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func downloadWanted() {
        guard !wantedName.isEmpty else { return }
        let name = wantedName
        Task {
            // Il nome resta nel campo se il computer dice no: si corregge.
            if await session.manage(.download(name)) == .accepted { wanted = "" }
        }
    }
}

/// Un motore: acceso o spento, con quale modello, e i suoi comandi.
private struct EngineRow: View {
    let engine: PhoneModelEngine
    let canManage: Bool
    let ask: (PhoneModelAction) -> Void

    private var acting: Bool { engine.activity != nil }

    /// Di chi è il logo: del modello, o del motore quando il modello ha un
    /// nome che non lo dice («Normale»). Ollama tiene il suo.
    private var maker: String? {
        guard engine.id != "ollama" else { return nil }
        return ModelBrand.logo(of: engine.model) == nil ? engine.name : engine.model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ModelMark(model: maker, engine: engine.id, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(engine.up ? Neon.green : .white.opacity(0.3))
                            .frame(width: 9, height: 9)
                            .accessibilityHidden(true)
                        Text(engine.name).font(.headline).lineLimit(1)
                        if engine.inUse { Tag(text: "In uso", tint: Neon.peach) }
                    }
                    Text(ModelsCopy.engineLine(engine)).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if acting { ProgressView() }
            }
            if canManage && (engine.canControl || !engine.inUse || !engine.models.isEmpty) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { commands }
                    VStack(alignment: .leading, spacing: 8) { commands }
                }
                .buttonStyle(.neon(.quiet, .small))
                .disabled(acting)
            }
        }
    }

    @ViewBuilder private var commands: some View {
        if !engine.inUse {
            Button("Usa questo") { ask(.useEngine(engine.id)) }.buttonStyle(.neon(.violet, .small))
        }
        if engine.canControl {
            Button(engine.up ? "Spegni" : "Accendi") {
                ask(engine.up ? .stopEngine(engine.id) : .startEngine(engine.id))
            }
        }
        if engine.canControl && !engine.models.isEmpty { modelMenu }
    }

    private var modelMenu: some View {
        Menu {
            ForEach(engine.models) { model in
                Button {
                    ask(.chooseModel(engine: engine.id, model: model.id))
                } label: {
                    if model.chosen {
                        Label(model.title, systemImage: "checkmark")
                    } else {
                        Text(model.title)
                    }
                    if !model.line.isEmpty { Text(model.line) }
                }
                .disabled(model.chosen && (model.loaded || !engine.up))
            }
        } label: {
            HStack(spacing: 6) {
                Text("Modello")
                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
            }
        }
    }
}

/// Un modello di Ollama: quanto pesa, cosa sa fare, a cosa serve, e il menu
/// con le azioni.
private struct InstalledModelRow: View {
    let model: PhoneInstalledModel
    let state: PhoneModelsState
    let ask: (PhoneModelAction) -> Void
    let delete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ModelMark(model: model.name)
            VStack(alignment: .leading, spacing: 4) {
                Text(model.name).font(.body.weight(.semibold))
                Text(ModelsCopy.details(model)).font(.caption).foregroundStyle(.secondary)
                let abilities = ModelsCopy.abilities(model)
                if !abilities.isEmpty {
                    Text(abilities.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
                if model.loaded || !model.roles.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { tags }
                        VStack(alignment: .leading, spacing: 6) { tags }
                    }
                }
            }
            Spacer(minLength: 0)
            if let busy = model.busy {
                HStack(spacing: 6) {
                    Text(busy).font(.caption).foregroundStyle(.secondary)
                    ProgressView()
                }
            } else if state.canManage {
                actions
            }
        }
    }

    @ViewBuilder private var tags: some View {
        if model.loaded { Tag(text: "In memoria", tint: Neon.green) }
        ForEach(model.roles, id: \.self) { Tag(text: $0) }
    }

    private var actions: some View {
        Menu {
            if model.loaded {
                Button { ask(.unload(model.name)) } label: {
                    Label("Togli dalla memoria", systemImage: "eject")
                }
            } else {
                Button { ask(.load(model.name)) } label: {
                    Label("Carica in memoria", systemImage: "memorychip")
                }
                .disabled(!model.canLoad)
            }
            Section("Usa per") {
                ForEach(PhoneModelRole.allCases.filter(allowed), id: \.self) { role in
                    Button(ModelsCopy.role(role)) { ask(.use(model.name, role)) }
                }
            }
            Button(role: .destructive, action: delete) {
                Label("Elimina dal computer", systemImage: "trash")
            }
            .disabled(!model.canDelete)
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.bold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Azioni per \(model.name)")
    }

    private func allowed(_ role: PhoneModelRole) -> Bool {
        switch role {
        case .chat: return true
        case .reserve: return state.canUseAsReserve
        case .images: return model.images
        }
    }
}

private struct SuggestionRow: View {
    let suggestion: PhoneModelSuggestion
    let canDownload: Bool
    let download: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ModelMark(model: suggestion.name)
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.title).font(.body.weight(.semibold))
                Text(line).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            RoundButton(title: "Scarica \(suggestion.title) sul computer", symbol: "arrow.down", action: download)
                .disabled(!canDownload)
                .opacity(canDownload ? 1 : 0.45)
        }
    }

    private var line: String {
        [suggestion.bytes.map(ModelsCopy.size), suggestion.rating, suggestion.note]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
#endif
