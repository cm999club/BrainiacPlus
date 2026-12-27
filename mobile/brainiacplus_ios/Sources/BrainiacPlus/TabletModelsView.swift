// NON VERIFICATO su un iPad vero: compila solo con l'SDK iOS.
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// I modelli che girano dentro l'iPad: scaricarli, tenerli, eliminarli.
struct TabletModelCards: View {
    let chat: TabletChat

    @Environment(Router.self) private var router
    @State private var deleting: TabletModel?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Hint(text: TabletCopy.intro)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)], spacing: 16) {
                ForEach(TabletModel.all) { model in
                    TabletModelCard(
                        model: model, store: chat.store,
                        open: { router.open(.tabletChat(model)) }, delete: { deleting = model })
                }
            }
            Hint(text: "\(TabletCopy.download) \(TabletCopy.trial)")
            Button("Licenze dei componenti") { router.open(.licences) }
                .buttonStyle(.neon(.quiet, .small))
        }
        .alert(
            "Eliminare il modello dall'iPad?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { model in
            Button("Elimina", role: .destructive) { chat.store.delete(model) }
            Button("Annulla", role: .cancel) {}
        } message: { model in
            Text("Liberi \(TabletCopy.size(model)). \(TabletCopy.deleted)")
        }
    }
}

private struct TabletModelCard: View {
    let model: TabletModel
    let store: TabletModelStore
    let open: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                ModelMark(model: model.title, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.title).font(.title3.bold())
                    Text("\(TabletCopy.size(model)) · \(model.note)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            switch store.phase(model) {
            case .ready:
                if let obstacle { Warning(text: obstacle) }
                HStack(spacing: 10) {
                    Button(action: open) { Label("Apri la chat", systemImage: "bubble.left") }
                        .buttonStyle(.neon(.warm))
                        .disabled(obstacle != nil)
                    deleteButton
                }
            case .downloading(let received):
                Bar(value: Double(received) / Double(model.bytes))
                HStack {
                    Text(TabletCopy.progress(received, of: model))
                        .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button("Ferma") { Task { await store.stop(model) } }.buttonStyle(.neon(.quiet, .small))
                }
            case .checking:
                HStack(spacing: 10) {
                    ProgressView()
                    Text(TabletCopy.checking).font(.subheadline).foregroundStyle(.secondary)
                }
            case .failed(let reason):
                Warning(text: reason)
                download
            case .absent:
                download
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private var obstacle: String? { TabletCopy.obstacle(store.fit(model)) }

    @ViewBuilder private var download: some View {
        if let obstacle { Warning(text: obstacle) }
        HStack(spacing: 10) {
            Button { store.download(model) } label: {
                Label("Scarica sull'iPad", systemImage: "arrow.down.circle")
            }
            .buttonStyle(.neon(.violet))
            .disabled(obstacle != nil)
            // Quello che è rimasto di uno scaricamento a metà occupa spazio.
            if FileManager.default.fileExists(atPath: TabletModelFiles.directory(model).path) { deleteButton }
        }
    }

    private var deleteButton: some View {
        Button("Elimina", role: .destructive, action: delete).buttonStyle(.neon(.danger))
    }
}

/// La chat col modello dell'iPad. Il modello sta in memoria solo finché si
/// vede questa schermata.
struct TabletChatView: View {
    let chat: TabletChat
    let model: TabletModel
    /// Il progetto dell'iPad in cui lavora; senza, conversa soltanto.
    var project: TabletProject?

    @State private var draft = ""

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if chat.messages.isEmpty {
                        EmptyChat(text: project == nil ? TabletCopy.empty : TabletCopy.emptyWork)
                    }
                    ForEach(chat.messages) { message in
                        VStack(alignment: .leading, spacing: 8) {
                            if let steps = chat.steps[message.id] { TabletSteps(steps: steps) }
                            if !message.content.isEmpty || chat.running {
                                MessageBubble(message: message, speaker: model.title)
                            }
                        }
                        .id(message.id)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .readableColumn(900)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: chat.messages.last) {
                guard let last = chat.messages.last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
        .safeAreaInset(edge: .bottom) { composer.overNight() }
        .background { CosmicBackdrop() }
        .navigationTitle(project?.name ?? model.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    ModelMark(model: model.title, size: 28)
                    Text(model.title).font(.headline)
                    Text(project?.name ?? "su questo iPad").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                if chat.running {
                    Button { chat.stop() } label: { Label("Ferma", systemImage: "stop.circle") }
                } else {
                    Button { Task { await chat.restart() } } label: {
                        Label(ChatCopy.newChat, systemImage: "square.and.pencil")
                    }
                    .disabled(chat.messages.isEmpty)
                }
            }
        }
        .onAppear { chat.open(model, in: project) }
        .onDisappear { chat.close() }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let failure = chat.failure {
                Warning(text: failure)
            } else if chat.opening {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(TabletCopy.opening).font(.caption).foregroundStyle(.secondary)
                }
            } else if let speed = chat.speed.flatMap(TabletCopy.speed) {
                Text(speed).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            MessageField(
                placeholder: TabletCopy.placeholder, draft: $draft, sending: chat.running,
                canSend: chat.ready && !chat.running && ChatCompose.cleaned(draft) != nil
            ) {
                EmptyView()
            } send: {
                chat.send(draft)
                draft = ""
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .readableColumn(940)
    }
}

/// Le licenze di MLX e delle librerie che porta con sé: chiedono di viaggiare
/// con l'app.
struct LicencesView: View {
    private let text = Bundle.main.url(forResource: "Licenze", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    var body: some View {
        Page(title: "Licenze", column: 860) {
            Text(text)
                .font(.footnote.monospaced())
                .textSelection(.enabled)
        }
    }
}
#endif
