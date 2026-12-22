// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// La sezione «Modelli»: i motori AI del computer e i modelli di Ollama, con
/// le azioni della scheda Motore (accendere, cambiare modello, scaricare,
/// caricare in memoria, eliminare). Lavora il computer; qui si guarda e si
/// chiede. Su iPad largo motori e modelli stanno affiancati.
struct ModelsView: View {
    @Bindable var session: SessionClient

    /// Un'azione che interromperebbe del lavoro, col motivo del computer.
    @State private var interrupting: Interruption?
    @State private var deleting: PhoneInstalledModel?
    @State private var wanted = ""

    private struct Interruption {
        let action: PhoneModelAction
        let reason: String
    }

    /// Da questa larghezza le due colonne ci stanno comode.
    private static let twoColumns: CGFloat = 820

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                if let state = session.models, proxy.size.width >= Self.twoColumns {
                    HStack(spacing: 0) {
                        List {
                            leading(state)
                            downloads(state)
                        }
                        Divider()
                        List { installedSection(state) }
                    }
                } else {
                    List {
                        SessionStateSection(session: session)
                        if let state = session.models {
                            leading(state)
                            installedSection(state)
                            downloads(state)
                        } else if session.state == .open {
                            Section {
                                if let failure = session.modelsFailure {
                                    Text(failure)
                                } else {
                                    ProgressView()
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Modelli")
            .refreshable { await session.refreshModels() }
            .task { await poll() }
            .sessionNotice(session)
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
        .onAppear { session.attach() }
        .onDisappear { session.detach() }
    }

    /// Più spesso mentre qualcosa si muove (uno scaricamento, un motore che
    /// si accende), altrimenti al passo delle altre schede.
    private func poll() async {
        while !Task.isCancelled {
            if session.state == .open { await session.refreshModels() }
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

    /// Quello che si guarda per primo: esito, scaricamento, motori.
    @ViewBuilder private func leading(_ state: PhoneModelsState) -> some View {
        if session.state != .open { SessionStateSection(session: session) }
        if !state.canManage {
            Section { Label(ModelsCopy.readOnly, systemImage: "eye") }
        }
        if let outcome = session.modelsOutcome {
            Section {
                HStack(alignment: .top) {
                    Label {
                        Text(outcome.text.isEmpty ? (outcome.ok ? "Fatto." : "Non è riuscito.") : outcome.text)
                    } icon: {
                        Image(systemName: outcome.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(outcome.ok ? Color.green : Color.orange)
                    }
                    Spacer()
                    Button { session.dismissModelsOutcome() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Chiudi")
                }
            }
        }
        if let download = state.download { downloadSection(download, state) }
        Section {
            ForEach(state.engines) { engine in
                EngineRow(engine: engine, canManage: state.canManage) { ask($0) }
            }
        } header: {
            Text("Motori")
        } footer: {
            if let machine = ModelsCopy.machine(state) { Text(machine) }
        }
    }

    private func downloadSection(_ download: PhoneModelDownload, _ state: PhoneModelsState) -> some View {
        Section("Il computer scarica") {
            VStack(alignment: .leading, spacing: 8) {
                Text(download.model).font(.body.weight(.medium))
                if let fraction = download.fraction {
                    ProgressView(value: fraction)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
                if !download.line.isEmpty {
                    Text(download.line).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                if state.canManage && download.canCancel {
                    Button("Ferma lo scaricamento", role: .destructive) { ask(.cancelDownload(download.model)) }
                        .buttonStyle(.borderless)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func installedSection(_ state: PhoneModelsState) -> some View {
        Section {
            if !state.ollamaUp {
                Text(ModelsCopy.ollamaOff).foregroundStyle(.secondary)
            } else if !state.ollamaRead {
                Text(ModelsCopy.ollamaUnread).foregroundStyle(.secondary)
            } else if state.models.isEmpty {
                Text(ModelsCopy.noModels).foregroundStyle(.secondary)
            }
            ForEach(state.models) { model in
                InstalledModelRow(model: model, state: state, ask: { ask($0) }, delete: { deleting = model })
            }
        } header: {
            Text("Modelli sul computer")
        } footer: {
            if let blocked = state.ollamaBlocked { Text(blocked) }
        }
    }

    @ViewBuilder private func downloads(_ state: PhoneModelsState) -> some View {
        if state.ollamaUp {
            if !state.toDownload.isEmpty {
                Section("Consigliati per il tuo computer") {
                    ForEach(state.toDownload) { suggestion in
                        SuggestionRow(
                            suggestion: suggestion,
                            canDownload: state.canManage && state.download == nil
                        ) { ask(.download(suggestion.name)) }
                    }
                }
            }
            if state.canManage {
                Section {
                    HStack {
                        TextField("Un altro modello, es. qwen3:8b", text: $wanted)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .submitLabel(.go)
                            .onSubmit(downloadWanted)
                        Button("Scarica", action: downloadWanted)
                            .buttonStyle(.borderless)
                            .disabled(wantedName.isEmpty || state.download != nil)
                    }
                } header: {
                    Text("Scarica per nome")
                } footer: {
                    Text(ModelsCopy.downloadHint)
                }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Circle()
                    .fill(engine.up ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(engine.name).font(.headline)
                        if engine.inUse { Badge(text: "In uso") }
                    }
                    Text(ModelsCopy.engineLine(engine)).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if acting { ProgressView() }
            }
            if canManage && (engine.canControl || !engine.inUse || !engine.models.isEmpty) {
                HStack {
                    if engine.canControl {
                        Button(engine.up ? "Spegni" : "Accendi") {
                            ask(engine.up ? .stopEngine(engine.id) : .startEngine(engine.id))
                        }
                    }
                    if !engine.inUse {
                        Button("Usa questo") { ask(.useEngine(engine.id)) }
                    }
                    if engine.canControl && !engine.models.isEmpty { modelMenu }
                }
                .buttonStyle(.bordered)
                .disabled(acting)
            }
        }
        .padding(.vertical, 4)
        // Se no la riga che divide i motori parte dal testo dell'ultimo
        // pulsante, ogni volta in un punto diverso.
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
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
            VStack(alignment: .leading, spacing: 4) {
                Text(model.name).font(.body.weight(.medium))
                Text(ModelsCopy.details(model)).font(.caption).foregroundStyle(.secondary)
                let abilities = ModelsCopy.abilities(model)
                if !abilities.isEmpty {
                    Text(abilities.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
                if model.loaded || !model.roles.isEmpty {
                    HStack(spacing: 6) {
                        if model.loaded { Badge(text: "In memoria", tint: .green) }
                        ForEach(model.roles, id: \.self) { Badge(text: $0) }
                    }
                }
            }
            Spacer()
            if let busy = model.busy {
                HStack(spacing: 6) {
                    Text(busy).font(.caption).foregroundStyle(.secondary)
                    ProgressView()
                }
            } else if state.canManage {
                actions
            }
        }
        .padding(.vertical, 2)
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
            Image(systemName: "ellipsis.circle").font(.title3)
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
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.title).font(.body.weight(.medium))
                Text(line).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: download) {
                Image(systemName: "arrow.down.circle").font(.title3)
            }
            .buttonStyle(.borderless)
            .disabled(!canDownload)
            .accessibilityLabel("Scarica \(suggestion.title) sul computer")
        }
    }

    private var line: String {
        [suggestion.bytes.map(ModelsCopy.size), suggestion.rating, suggestion.note]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

private struct Badge: View {
    let text: String
    var tint: Color = .accentColor

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.16), in: Capsule())
            .foregroundStyle(tint)
    }
}
#endif
