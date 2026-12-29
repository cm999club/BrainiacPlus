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
                title: ChatCopy.newChat, symbol: "square.and.pencil", kind: .warm,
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
            .glass(radius: 13, stroke: Neon.orange.opacity(0.5))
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
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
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
                            .glass(radius: 13)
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
                title: ChatCopy.newChat, symbol: "square.and.pencil", kind: .warm,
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
    /// Le voci da mostrare: si ricompongono quando cambiano i messaggi, non a
    /// ogni lettera scritta nel campo.
    @State private var entries: [ChatEntry] = []
    @State private var grouper = ChatGrouper()
    @State private var height: CGFloat = 0
    /// Chi legge è in fondo: solo allora la chat segue la risposta che cresce.
    @State private var isAtEnd = true
    /// La chat è già stata portata in fondo la prima volta.
    @State private var opened = false

    private static let end = "end"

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

    /// Le domande dell'agente nate in questa chat.
    private var waiting: [PhoneInteractionItem] {
        session.interactions.filter { $0.project == chat.project && $0.sessionId == chat.sessionId }
    }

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
                thread
            }
            .coordinateSpace(.named(Self.end))
            .background {
                GeometryReader { space in
                    Color.clear.onChange(of: space.size.height, initial: true) { height = space.size.height }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: transcript.messages, initial: true) { regroup() }
            .onChange(of: isRunning) { regroup() }
            .onChange(of: entries) { old, new in
                // Quello che si è appena scritto si vede sempre; il resto non
                // strappa via chi sta rileggendo più su.
                if !opened && !new.isEmpty {
                    opened = true
                    toEnd(proxy)
                } else if isAtEnd || (new.last?.id != old.last?.id && new.last?.isQuestion == true) {
                    proxy.scrollTo(Self.end, anchor: .bottom)
                }
            }
            .onChange(of: waiting.map(\.id)) {
                if isAtEnd { toEnd(proxy) }
            }
            .overlay(alignment: .bottom) {
                if !isAtEnd && !waiting.isEmpty {
                    Button(ChatCopy.waitsForYou) {
                        withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(Self.end, anchor: .bottom) }
                    }
                    .buttonStyle(.neon(.warm, .small))
                    .padding(16)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !isAtEnd && waiting.isEmpty {
                    RoundButton(title: ChatCopy.toLatest, symbol: "arrow.down", selected: true) {
                        withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(Self.end, anchor: .bottom) }
                    }
                    .padding(16)
                }
            }
        }
        .safeAreaInset(edge: .bottom) { composer.overNight() }
        .isola(title, subtitle: whose, actions: isRunning ? [stop] : [], extra: {
            // Scollegato, l'ultima lettura non è più vera.
            if session.isOpen, let internet = session.status?.internet {
                ComputerInternetGlobe(internet: internet).frame(minWidth: 40, minHeight: 44)
            }
        })
        .background { CosmicBackdrop() }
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

    /// Di quale progetto è, se il titolo non lo dice già.
    private var whose: String {
        guard let path = chat.project else { return ChatCopy.freeChat }
        let name = session.projects.first { $0.path == path }?.name ?? ComputerCopy.projectName(path)
        return name.flatMap { $0 == title ? nil : $0 } ?? "Chat del progetto"
    }

    private var stop: PageAction {
        PageAction(title: "Ferma", symbol: "stop.fill", kind: .danger) { Task { await session.stopChat(chat) } }
    }

    /// I messaggi, dal più vecchio, e in fondo le domande che aspettano la
    /// persona o «Sta rispondendo…».
    private var thread: some View {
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
                EmptyChat(
                    text: ChatCopy.empty, title: ChatCopy.emptyTitle,
                    starters: ChatCopy.starters(inProject: chat.project != nil)
                ) { draft = $0 }
            }
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                VStack(spacing: 12) {
                    if let day = ChatCopy.day(entry.at, after: index == 0 ? nil : entries[index - 1].at) {
                        DayDivider(text: day)
                    }
                    ChatEntryView(entry: entry)
                }
                .id(entry.id)
            }
            ForEach(waiting, id: \.id) { ChatInteraction(item: $0, session: session) }
            if isRunning && waiting.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(ChatCopy.running).font(.subheadline).foregroundStyle(Neon.peach)
                }
                .padding(.leading, 4)
            }
            Color.clear.frame(height: 1).id(Self.end).accessibilityHidden(true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .readableColumn(900)
        .background { endReader }
    }

    /// In fondo, e di nuovo quando le righe hanno la loro misura: appena
    /// arrivano sono più corte di come verranno disegnate, e la chat
    /// resterebbe aperta sui messaggi più vecchi.
    private func toEnd(_ proxy: ScrollViewProxy) {
        proxy.scrollTo(Self.end, anchor: .bottom)
        Task {
            for _ in 0..<2 {
                try? await Task.sleep(for: .milliseconds(120))
                proxy.scrollTo(Self.end, anchor: .bottom)
            }
        }
    }

    private func regroup() {
        entries = grouper.entries(transcript.messages, running: isRunning)
    }

    /// Quanto manca al fondo: entro mezzo schermo si è ancora «in fondo».
    private var endReader: some View {
        GeometryReader { space in
            let left = space.frame(in: .named(Self.end)).maxY - height
            Color.clear.onChange(of: left < max(160, height / 2)) { _, near in isAtEnd = near }
        }
    }

    // MARK: - Campo

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if loaded && session.isOpen {
                AgentAccessCard(session: session, resend: resendable)
            }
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

    /// Rimanda l'ultima richiesta della persona, senza toccare il campo; nil
    /// se non ce n'è una o adesso non si può mandare.
    private var resendable: (@MainActor () -> Void)? {
        guard !sending, !isRunning, !busyElsewhere,
              let asked = transcript.messages.last(where: \.isUser).flatMap({ ChatCompose.cleaned($0.content) })
        else { return nil }
        return { Task { await resend(asked) } }
    }

    private func resend(_ text: String) async {
        sending = true
        defer { sending = false }
        if await session.send(chat, text: text) {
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
    var title: String?
    /// Frasi pronte: un tocco le mette nel campo, poi si rileggono e si mandano.
    var starters: [String] = []
    var pick: (String) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 16) {
            Lei(pose: .talking, height: starters.isEmpty ? 260 : 210)
            if let title { Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader) }
            Text(text)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            VStack(spacing: 10) {
                ForEach(starters, id: \.self) { phrase in
                    Button(phrase) { pick(phrase) }.buttonStyle(.neon(.quiet, wide: true))
                }
            }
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
                    .background { RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Neon.send) }
            }
            .buttonStyle(.plain)
            .opacity(canSend ? 1 : 0.45)
            .accessibilityLabel("Invia")
            .disabled(!canSend)
        }
        .padding(7)
        .background(Neon.night.opacity(0.93), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .strokeBorder(Neon.violet.opacity(0.8), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}
#endif
