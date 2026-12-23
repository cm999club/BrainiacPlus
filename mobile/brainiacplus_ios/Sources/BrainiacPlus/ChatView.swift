// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI
import UIKit

/// Una chat aperta dall'elenco o appena creata.
struct OpenedChat: Hashable {
    let ref: PhoneChatRef
    let title: String
}

/// Le chat di un progetto del computer (nil = le chat libere): le più
/// recenti prima, con l'ultima riga e «Sta rispondendo…». Come l'elenco
/// delle chat del telefono Android.
struct ChatsListView: View {
    let project: String?
    let title: String
    let session: SessionClient

    @State private var chats: [PhoneChatItem] = []
    @State private var loaded = false
    @State private var creating = false
    @State private var opened: OpenedChat?

    var body: some View {
        List {
            if loaded && chats.isEmpty {
                Text(ChatCopy.noChats).foregroundStyle(.secondary)
            } else if !loaded {
                ProgressView()
            }
            ForEach(chats, id: \.id) { chat in
                NavigationLink {
                    ChatView(
                        chat: PhoneChatRef(project: project, sessionId: chat.id),
                        title: chat.title,
                        session: session
                    )
                } label: {
                    ChatRow(chat: chat, onComputer: isOnComputer(chat))
                }
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await createChat() }
                } label: {
                    Label(ChatCopy.newChat, systemImage: "square.and.pencil")
                }
                .disabled(creating)
            }
        }
        .navigationDestination(item: $opened) { chat in
            ChatView(chat: chat.ref, title: chat.title, session: session)
        }
        .refreshable { await reload() }
        .task {
            // Rilette a intervalli mentre l'elenco si vede: l'ultima riga e
            // «Sta rispondendo…» cambiano anche quando scrive il computer.
            while !Task.isCancelled {
                await reload()
                do { try await Task.sleep(for: SessionClient.refreshEvery) } catch { return }
            }
        }
    }

    private func isOnComputer(_ chat: PhoneChatItem) -> Bool {
        session.focus?.chat == PhoneChatRef(project: project, sessionId: chat.id)
    }

    private func reload() async {
        if let read = await session.chats(of: project) {
            chats = read.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
        }
        loaded = true
    }

    private func createChat() async {
        creating = true
        defer { creating = false }
        guard let ref = await session.newChat(in: project) else { return }
        await reload()
        let title = chats.first { $0.id == ref.sessionId }?.title ?? ChatCopy.newChat
        opened = OpenedChat(ref: ref, title: title)
    }
}

private struct ChatRow: View {
    let chat: PhoneChatItem
    let onComputer: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(chat.title).font(.body.weight(.medium)).lineLimit(1)
                if onComputer {
                    Image(systemName: "desktopcomputer")
                        .font(.caption)
                        .foregroundStyle(.tint)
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
                    .foregroundStyle(chat.running ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            }
        }
        .padding(.vertical, 2)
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

    @State private var transcript = ChatTranscript()
    @State private var loaded = false
    @State private var draft = ""
    @State private var sending = false
    @State private var loadingOlder = false

    /// Il computer mostra questa chat.
    private var isOnComputer: Bool { session.focus?.chat == chat }

    /// Il Core sta rispondendo in questa chat.
    private var isRunning: Bool { isOnComputer && session.focus?.busy == true }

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
                        .font(.footnote)
                        .frame(maxWidth: .infinity)
                        .disabled(loadingOlder)
                    }
                    if !loaded {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if transcript.messages.isEmpty {
                        Text(ChatCopy.empty)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .multilineTextAlignment(.center)
                            .padding(.top, 40)
                    }
                    ForEach(transcript.messages) { message in
                        MessageBubble(message: message).id(message.id)
                    }
                    if isRunning {
                        Label(ChatCopy.running, systemImage: "ellipsis.bubble")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .id("running")
                    }
                }
                .padding()
                .readableColumn(760)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: transcript.messages.last) {
                guard let last = transcript.messages.last else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
        .safeAreaInset(edge: .bottom) { composer }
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
        .task {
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
                Text(ChatCopy.busy).font(.caption).foregroundStyle(.secondary)
            } else if !isOnComputer {
                Text(ChatCopy.moves).font(.caption).foregroundStyle(.secondary)
            }
            MessageField(
                placeholder: ChatCopy.placeholder, draft: $draft, sending: sending, canSend: canSend
            ) { Task { await send() } }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .readableColumn(760)
        .background(.bar)
    }

    private var canSend: Bool {
        !sending && !isRunning && !busyElsewhere && ChatCompose.cleaned(draft) != nil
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

/// Il campo per scrivere e il pulsante per inviare, uguali in ogni chat.
struct MessageField: View {
    let placeholder: String
    @Binding var draft: String
    let sending: Bool
    let canSend: Bool
    let send: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(placeholder, text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(.background, in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.quaternary))
                .submitLabel(.send)
            Button(action: send) {
                Image(systemName: sending ? "hourglass" : "arrow.up.circle.fill")
                    .font(.system(size: 30))
            }
            .accessibilityLabel("Invia")
            .disabled(!canSend)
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
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(background, in: RoundedRectangle(cornerRadius: 16))
                .foregroundStyle(message.isUser ? Color.white : Color.primary)
            if !message.isUser { Spacer(minLength: 24) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message.isUser ? "Tu: \(message.content)" : "\(speaker): \(message.content)")
    }

    private var background: AnyShapeStyle {
        if message.isError { return AnyShapeStyle(Color.red.opacity(0.18)) }
        if message.isUser { return AnyShapeStyle(Color.accentColor) }
        return AnyShapeStyle(Color(uiColor: .secondarySystemBackground))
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
