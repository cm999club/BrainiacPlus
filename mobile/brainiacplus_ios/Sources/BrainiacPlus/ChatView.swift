// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI
import UIKit

/// Una chat aperta dall'elenco o appena creata.
struct OpenedChat: Hashable {
    let ref: PhoneChatRef
    let title: String
    /// Già scritto nel campo, da rileggere e mandare: una skill scelta.
    var draft = ""
}

/// La prima pagina della sezione «Chat»: con chi si parla, la chat aperta sul
/// computer, quelle libere e quelle dei progetti.
struct ChatHomeView: View {
    let session: SessionClient
    let tablet: TabletChat

    @Environment(Router.self) private var router

    var body: some View {
        if Router.hasTabletBrain && router.brain == .tablet {
            TabletChatHome(tablet: tablet)
        } else {
            ComputerChatHome(session: session)
        }
    }
}

/// «Computer» o «Questo iPad»: chi risponde, in cima alla chat.
struct BrainPicker: View {
    @Environment(Router.self) private var router

    var body: some View {
        if Router.hasTabletBrain {
            GlassPicker(
                options: [(Brain.computer, "Computer"), (.tablet, "Questo iPad")],
                selection: Binding(get: { router.brain }, set: { router.brain = $0 })
            )
            .frame(maxWidth: 280)
        }
    }
}

private struct ComputerChatHome: View {
    let session: SessionClient

    @Environment(Router.self) private var router
    @State private var chats = ChatListModel()

    var body: some View {
        Page(
            title: AppSection.chat.title,
            subtitle: subtitle,
            actions: [PageAction(
                title: ChatCopy.newChat, symbol: "square.and.pencil", warm: true,
                disabled: !session.isOpen || chats.creating
            ) { open(in: nil) }],
            refresh: { await chats.reload(nil, session) }
        ) {
            BrainPicker()
        } content: {
            LinkCard(session: session)
            if let chat = session.focus?.chat { onComputer(chat) }
            Columns(from: 760, share: 0.55) {
                GlassSection(title: ComputerCopy.freeChats, symbol: "bubble.left.and.bubble.right") {
                    ChatRows(model: chats, project: nil, session: session)
                }
            } trailing: {
                if !session.projects.isEmpty { projects }
            }
        }
        .task(id: session.isOpen) { if session.isOpen { await chats.follow(nil, session) } }
    }

    private var subtitle: String? {
        guard session.isOpen else { return nil }
        if let model = session.status?.engine?.model { return "Risponde \(model), sul computer" }
        return "Risponde il computer"
    }

    private func open(in project: String?) {
        Task {
            guard let ref = await chats.create(project, session) else { return }
            router.open(.chat(OpenedChat(ref: ref, title: ChatCopy.newChat)))
        }
    }

    private func onComputer(_ chat: PhoneChatRef) -> some View {
        let name = title(of: chat.project)
        return Button { router.open(.chat(OpenedChat(ref: chat, title: name))) } label: {
            HStack(spacing: 14) {
                SymbolTile(symbol: "desktopcomputer", tint: Neon.peach)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ComputerCopy.chatOnComputer).font(.headline)
                    Text(session.focus?.busy == true ? "\(name) · \(ChatCopy.running)" : name)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Neon.peach)
            }
            .padding(14)
            .glass(radius: 20, stroke: Neon.orange.opacity(0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func title(of path: String?) -> String {
        guard let path else { return ChatCopy.freeChat }
        return session.projects.first { $0.path == path }?.name ?? ComputerCopy.projectName(path) ?? ChatCopy.freeChat
    }

    private var projects: some View {
        GlassSection(title: "Nei progetti", symbol: "folder") {
            VStack(spacing: 10) {
                ForEach(session.projects, id: \.path) { project in
                    Button { router.open(.chats(project)) } label: {
                        HStack(spacing: 12) {
                            Cover(art: ProjectCover.art(project))
                                .frame(width: 58, height: 40)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            Text(project.name).font(.body.weight(.semibold)).lineLimit(1)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// La chat col modello dell'iPad, o l'invito a scaricarne uno.
private struct TabletChatHome: View {
    let tablet: TabletChat

    @Environment(Router.self) private var router

    var body: some View {
        Page(title: AppSection.chat.title, subtitle: "Risponde questo iPad, anche senza rete", refresh: nil) {
            BrainPicker()
        } content: {
            HStack(alignment: .center, spacing: 20) {
                Lei(pose: .talking, height: 300)
                VStack(alignment: .leading, spacing: 14) {
                    Hint(text: TabletCopy.intro)
                    let ready = TabletModel.all.filter { tablet.store.phase($0) == .ready }
                    ForEach(ready) { model in
                        Button { router.open(.tabletChat(model)) } label: {
                            HStack(spacing: 14) {
                                ModelMark(model: model.title)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(model.title).font(.headline)
                                    Text(model.note).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Text("Scrivi").font(.subheadline.weight(.bold)).foregroundStyle(Neon.peach)
                            }
                            .multilineTextAlignment(.leading)
                            .padding(14)
                            .glass(radius: 20)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if ready.isEmpty {
                        Button { router.go(.models) } label: {
                            Label("Scarica un modello", systemImage: "arrow.down.circle")
                        }
                        .buttonStyle(.neon(.warm))
                    }
                }
            }
        }
    }
}

/// Le chat di un progetto, o quelle libere, lette a intervalli: l'ultima
/// riga e «Sta rispondendo…» cambiano anche quando scrive il computer.
@MainActor
@Observable
final class ChatListModel {
    private(set) var chats: [PhoneChatItem] = []
    private(set) var loaded = false
    private(set) var creating = false

    func reload(_ project: String?, _ session: SessionClient) async {
        if let read = await session.chats(of: project) {
            chats = read.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        }
        loaded = true
    }

    func follow(_ project: String?, _ session: SessionClient) async {
        while !Task.isCancelled {
            await reload(project, session)
            do { try await Task.sleep(for: SessionClient.refreshEvery) } catch { return }
        }
    }

    func create(_ project: String?, _ session: SessionClient) async -> PhoneChatRef? {
        creating = true
        defer { creating = false }
        return await session.newChat(in: project)
    }
}

/// Le chat di un progetto del computer (nil = le chat libere).
struct ChatsListView: View {
    let project: PhoneProjectItem?
    let session: SessionClient

    @Environment(Router.self) private var router
    @State private var chats = ChatListModel()

    var body: some View {
        Page(
            title: project?.name ?? ComputerCopy.freeChats,
            actions: [PageAction(
                title: ChatCopy.newChat, symbol: "square.and.pencil", warm: true,
                disabled: !session.isOpen || chats.creating
            ) { create() }],
            column: 860,
            refresh: { await chats.reload(project?.path, session) }
        ) {
            LinkCard(session: session)
            ChatRows(model: chats, project: project, session: session)
                .padding(16)
                .glass()
        }
        .task(id: session.isOpen) { if session.isOpen { await chats.follow(project?.path, session) } }
    }

    private func create() {
        Task {
            guard let ref = await chats.create(project?.path, session) else { return }
            router.open(.chat(OpenedChat(ref: ref, title: project?.name ?? ChatCopy.newChat)))
        }
    }
}

private struct ChatRows: View {
    let model: ChatListModel
    let project: PhoneProjectItem?
    let session: SessionClient

    @Environment(Router.self) private var router

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !model.loaded {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
            } else if model.chats.isEmpty {
                Hint(text: ChatCopy.noChats)
            }
            ForEach(model.chats, id: \.id) { chat in
                if chat.id != model.chats.first?.id { GlassDivider() }
                let ref = PhoneChatRef(project: project?.path, sessionId: chat.id)
                Button { router.open(.chat(OpenedChat(ref: ref, title: chat.title))) } label: {
                    ChatRow(chat: chat, onComputer: session.focus?.chat == ref)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ChatRow: View {
    let chat: PhoneChatItem
    let onComputer: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(chat.title).font(.body.weight(.semibold)).lineLimit(1)
                if onComputer {
                    Image(systemName: "desktopcomputer")
                        .font(.caption)
                        .foregroundStyle(Neon.peach)
                        .accessibilityLabel(ChatCopy.onComputer)
                }
            }
            if let preview = chat.preview {
                Text(preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            let subtitle = ChatCopy.subtitle(chat)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(chat.running ? Neon.peach : Color.white.opacity(0.55))
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Una chat col Core del computer: i messaggi, la risposta che cresce dal
/// vivo, e il campo per scrivere. Scrivere porta il computer su questa
/// chat; in modalità Agente l'agente lavora solo se il pannello del
/// computer lo permette a questo iPhone, altrimenti conversa soltanto (lo
/// decide il computer).
struct ChatView: View {
    let chat: PhoneChatRef
    let title: String
    let session: SessionClient

    @Environment(Router.self) private var router
    @State private var transcript = ChatTranscript()
    @State private var loaded = false
    @State private var draft: String
    @State private var sending = false
    @State private var loadingOlder = false

    init(chat: PhoneChatRef, title: String, draft: String, session: SessionClient) {
        self.chat = chat
        self.title = title
        self.session = session
        _draft = State(initialValue: draft)
    }

    /// Il computer mostra questa chat.
    private var isOnComputer: Bool { session.focus?.chat == chat }

    /// Il Core sta rispondendo in questa chat.
    private var isRunning: Bool { isOnComputer && session.focus?.busy == true }

    /// L'agente legge quello che si scrive mentre lavora: chiede lo stesso
    /// permesso di rispondere alle sue domande.
    private var adds: Bool {
        isRunning && session.canAnswer && session.focus?.readsWhileWorking == true
    }

    /// Il Core lavora altrove: il computer rifiuterebbe l'invio.
    private var busyElsewhere: Bool { !isOnComputer && session.focus?.busy == true }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if transcript.more {
                        Button(loadingOlder ? "…" : ChatCopy.older) {
                            Task { await loadOlder() }
                        }
                        .buttonStyle(.neon(.quiet, .small))
                        .frame(maxWidth: .infinity)
                        .disabled(loadingOlder)
                    }
                    if !loaded {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if transcript.messages.isEmpty {
                        EmptyChat(text: ChatCopy.empty)
                    }
                    ForEach(transcript.messages) { message in
                        MessageBubble(message: message).id(message.id)
                    }
                    if isRunning {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text(ChatCopy.running).font(.subheadline).foregroundStyle(Neon.peach)
                        }
                        .padding(.leading, 4)
                        .id("running")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .readableColumn(900)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: transcript.messages.last) {
                guard let last = transcript.messages.last else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
        .safeAreaInset(edge: .bottom) { composer.overNight() }
        .background { CosmicBackdrop() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isRunning {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await session.stopChat(chat) }
                    } label: {
                        Label("Ferma", systemImage: "stop.circle")
                    }
                }
            }
        }
        .task(id: session.isOpen) {
            guard session.isOpen else { return }
            session.chatListener = { event in handle(event) }
            // La lettura a intervalli copre quello che gli eventi non
            // portano: il computer spinge solo la chat che mostra.
            while !Task.isCancelled {
                await reload()
                do { try await Task.sleep(for: SessionClient.refreshEvery) } catch { break }
            }
        }
        .onDisappear { session.chatListener = nil }
    }

    // MARK: - Campo

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if busyElsewhere {
                note(ChatCopy.busy)
            } else if !isOnComputer {
                note(ChatCopy.moves)
            }
            MessageField(
                placeholder: ChatCopy.placeholder, draft: $draft, sending: sending, canSend: canSend
            ) {
                RoundButton(title: AppSection.voice.title, symbol: "mic") { router.go(.voice) }
            } send: {
                Task { await send() }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .readableColumn(940)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).padding(.leading, 18)
    }

    private var canSend: Bool {
        !sending && (!isRunning || adds) && !busyElsewhere && ChatCompose.cleaned(draft) != nil
    }

    // MARK: - Azioni

    private func reload() async {
        if let page = await session.read(chat) {
            transcript.load(page)
        }
        loaded = true
    }

    private func loadOlder() async {
        guard let oldest = transcript.oldestId else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        if let page = await session.read(chat, before: oldest) {
            transcript.prepend(page)
        }
    }

    private func send() async {
        guard canSend else { return }
        sending = true
        defer { sending = false }
        if await session.send(chat, text: draft) {
            draft = ""
            // Il messaggio della persona torna come evento; se il computer
            // non mostrava la chat, la lettura subito dopo lo porta.
            try? await Task.sleep(for: .milliseconds(400))
            await reload()
        }
    }

    private func handle(_ event: ChatEvent) {
        switch event {
        case .message(let ref, let message) where ref == chat:
            transcript.receive(message)
        case .delta(let ref, let messageId, let text) where ref == chat:
            transcript.apply(messageId: messageId, text: text)
        case .done(let ref) where ref == chat:
            Task { await reload() }
        default:
            break
        }
    }
}

/// Una chat ancora vuota: «lei» e cosa succede quando si scrive.
struct EmptyChat: View {
    let text: String

    var body: some View {
        VStack(spacing: 16) {
            Lei(pose: .talking, height: 260)
            Text(text)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24)
    }
}

/// Il campo per scrivere e il pulsante per inviare, uguali in ogni chat.
struct MessageField<Leading: View>: View {
    let placeholder: String
    @Binding var draft: String
    let sending: Bool
    let canSend: Bool
    /// I pulsanti prima del campo.
    @ViewBuilder var leading: Leading
    let send: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            leading
            TextField(placeholder, text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .padding(.horizontal, 8)
                .padding(.vertical, 11)
                .frame(minHeight: 44)
                .submitLabel(.send)
            Button(action: send) {
                Image(systemName: sending ? "hourglass" : "arrow.up")
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background { Circle().fill(Neon.send) }
            }
            .buttonStyle(.plain)
            .opacity(canSend ? 1 : 0.45)
            .accessibilityLabel("Invia")
            .disabled(!canSend)
        }
        .padding(7)
        .background(Neon.night.opacity(0.93), in: RoundedRectangle(cornerRadius: 29, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 29, style: .continuous)
                .strokeBorder(Neon.violet.opacity(0.8), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

/// Un messaggio: quelli della persona a destra, del Core a sinistra; un
/// errore del computer in rosso. Il testo del Core legge il Markdown in
/// riga (grassetto, codice, link).
struct MessageBubble: View {
    let message: PhoneChatMessage
    /// Chi risponde, per VoiceOver.
    var speaker = "Core"

    var body: some View {
        HStack {
            if message.isUser { Spacer(minLength: 48) }
            Text(rendered)
                .textSelection(.enabled)
                .foregroundStyle(.white)
                .lineSpacing(3)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background { bubble }
            if !message.isUser { Spacer(minLength: 24) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message.isUser ? "Tu: \(message.content)" : "\(speaker): \(message.content)")
    }

    private var bubble: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return ZStack {
            if !message.isUser { shape.fill(Neon.pane) }
            shape.fill(fill)
            if !message.isUser { shape.strokeBorder(.white.opacity(0.14), lineWidth: 1) }
        }
    }

    private var fill: AnyShapeStyle {
        if message.isError { return AnyShapeStyle(Neon.red.opacity(0.22)) }
        if message.isUser { return AnyShapeStyle(Neon.cool) }
        return AnyShapeStyle(.white.opacity(0.1))
    }

    private var rendered: AttributedString {
        let text = message.content.isEmpty ? "…" : message.content
        guard !message.isUser,
              let markdown = try? AttributedString(
                  markdown: text,
                  options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
              )
        else { return AttributedString(text) }
        return markdown
    }
}
#endif
