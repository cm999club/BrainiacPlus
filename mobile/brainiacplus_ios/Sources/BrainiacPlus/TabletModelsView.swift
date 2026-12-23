// NON VERIFICATO su un iPad vero: compila solo con l'SDK iOS.
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// La sezione «Su questo iPad»: i modelli che girano qui dentro, da
/// scaricare, tenere o eliminare, e la chat con quello scelto.
struct TabletModelsView: View {
    let chat: TabletChat

    @State private var path: [String]
    @State private var deleting: TabletModel?

    init(chat: TabletChat) {
        self.chat = chat
        // Il modello è già in memoria (o nelle foto della CI): dritti in chat.
        _path = State(initialValue: chat.ready ? [chat.model?.id].compactMap { $0 } : [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(TabletModel.all) { model in
                        TabletModelRow(
                            model: model, store: chat.store,
                            open: { path = [model.id] }, delete: { deleting = model })
                    }
                } header: {
                    Text(TabletCopy.intro).textCase(nil).font(.subheadline)
                } footer: {
                    Text(TabletCopy.download)
                }
                Section {
                    NavigationLink("Licenze dei componenti") { LicencesView() }
                } footer: {
                    Text(TabletCopy.trial)
                }
            }
            .navigationTitle(TabletCopy.title)
            .navigationDestination(for: String.self) { id in
                if let model = TabletModel.all.first(where: { $0.id == id }) {
                    TabletChatView(chat: chat, model: model)
                }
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
}

private struct TabletModelRow: View {
    let model: TabletModel
    let store: TabletModelStore
    let open: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.title).font(.headline)
                Text("\(TabletCopy.size(model)) · \(model.note)").font(.subheadline).foregroundStyle(.secondary)
            }
            switch store.phase(model) {
            case .ready:
                if let obstacle { warning(obstacle) }
                HStack {
                    Button("Apri la chat", action: open)
                        .buttonStyle(.borderedProminent)
                        .disabled(obstacle != nil)
                    deleteButton
                }
            case .downloading(let received):
                ProgressView(value: Double(received), total: Double(model.bytes))
                HStack {
                    Text(TabletCopy.progress(received, of: model))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button("Ferma") { Task { await store.stop(model) } }.buttonStyle(.bordered)
                }
            case .checking:
                HStack(spacing: 8) {
                    ProgressView()
                    Text(TabletCopy.checking).font(.subheadline).foregroundStyle(.secondary)
                }
            case .failed(let reason):
                warning(reason)
                download
            case .absent:
                download
            }
        }
        .padding(.vertical, 6)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    private var obstacle: String? { TabletCopy.obstacle(store.fit(model)) }

    @ViewBuilder private var download: some View {
        if let obstacle { warning(obstacle) }
        HStack {
            Button { store.download(model) } label: {
                Label("Scarica sull'iPad", systemImage: "arrow.down.circle")
            }
            .buttonStyle(.bordered)
            .disabled(obstacle != nil)
            // Quello che è rimasto di uno scaricamento a metà occupa spazio.
            if FileManager.default.fileExists(atPath: TabletModelFiles.directory(model).path) { deleteButton }
        }
    }

    private var deleteButton: some View {
        Button("Elimina", role: .destructive, action: delete).buttonStyle(.bordered)
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange)
    }
}

/// La chat col modello dell'iPad. Il modello sta in memoria solo finché si
/// vede questa schermata.
struct TabletChatView: View {
    let chat: TabletChat
    let model: TabletModel

    @State private var draft = ""

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if chat.messages.isEmpty {
                        Text(TabletCopy.empty)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .padding(.top, 40)
                    }
                    ForEach(chat.messages) { message in
                        MessageBubble(message: message, speaker: model.title).id(message.id)
                    }
                }
                .padding()
                .readableColumn(760)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: chat.messages.last) {
                guard let last = chat.messages.last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
        .safeAreaInset(edge: .bottom) { composer }
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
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
        .onAppear { chat.open(model) }
        .onDisappear { chat.close() }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let failure = chat.failure {
                Label(failure, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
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
                chat.send(draft)
                draft = ""
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .readableColumn(760)
        .background(.bar)
    }
}

/// Le licenze di MLX e delle librerie che porta con sé: chiedono di viaggiare
/// con l'app.
private struct LicencesView: View {
    private let text = Bundle.main.url(forResource: "Licenze", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    var body: some View {
        ScrollView {
            Text(text)
                .font(.footnote.monospaced())
                .textSelection(.enabled)
                .padding()
                .readableColumn(760)
        }
        .navigationTitle("Licenze")
    }
}
#endif
