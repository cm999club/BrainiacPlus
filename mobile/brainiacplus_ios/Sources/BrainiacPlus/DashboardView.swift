// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// La Plancia: cosa ti aspetta, da dove ripartire, cosa succede adesso e i
/// progetti. In fondo, il campo per chiedere.
struct DashboardView: View {
    let session: SessionClient
    let client: LinkClient
    let tablet: TabletChat

    @Environment(Router.self) private var router
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.sheIsBeside) private var sheIsBeside

    var body: some View {
        Page(
            title: BoardCopy.title,
            subtitle: BoardCopy.headline(session.status, waiting: session.interactions.count),
            actions: session.isLinked
                ? [PageAction(title: CreationCopy.title, symbol: "plus", warm: true, disabled: !session.isOpen) {
                    router.open(.newProject)
                }] : [],
            refresh: { await session.refresh() }
        ) {
            if let status = session.status { Vitals(status: status) }
        } content: {
            LinkCard(session: session)
            if !session.interactions.isEmpty { waiting }
            if session.isLinked {
                Columns(from: 720, share: 0.62) {
                    if let project = BoardCopy.resume(session.projects, focus: session.focus, status: session.status) {
                        ResumeCard(project: project, session: session)
                    } else if session.isOpen {
                        InviteCard(session: session)
                    }
                } trailing: {
                    NowCard(session: session, tablet: tablet)
                }
                if session.projects.count > 1 { projects }
            } else if sheIsBeside {
                NowCard(session: session, tablet: tablet)
            } else {
                HStack(alignment: .center, spacing: 20) {
                    Lei(pose: .hello, height: width == .compact ? 220 : 320)
                    VStack(alignment: .leading, spacing: 14) {
                        Bubble(text: BoardCopy.said(nil, waiting: 0))
                        if Router.hasTabletBrain { NowCard(session: session, tablet: tablet) }
                    }
                }
                .frame(maxWidth: .infinity)
            }
            if width == .compact && session.isLinked { more }
        }
        .safeAreaInset(edge: .bottom) {
            if session.isLinked || tablet.store.firstReady != nil {
                AskBar(session: session, tablet: tablet).overNight()
            }
        }
    }

    private var waiting: some View {
        let count = session.interactions.count
        return Button { router.go(.agents) } label: {
            HStack(spacing: 14) {
                SymbolTile(symbol: "hand.raised.fill", tint: Neon.peach)
                VStack(alignment: .leading, spacing: 2) {
                    Text(count == 1 ? "Una domanda aspetta te" : "\(count) domande aspettano te").font(.headline)
                    if let first = session.interactions.first {
                        Text(first.title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text("Rispondi").font(.subheadline.weight(.bold)).foregroundStyle(Neon.peach)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Neon.peach)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .glass(stroke: Neon.orange.opacity(0.6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var projects: some View {
        GlassSection(title: "Progetti", symbol: "folder") {
            Button("Vedi tutti") { router.go(.projects) }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Neon.peach)
        } content: {
            ProjectGrid(projects: Array(session.projects.prefix(6)), session: session, minimum: 260)
        }
    }

    /// Su iPhone le sezioni senza una scheda in basso si aprono da qui.
    private var more: some View {
        VStack(spacing: 10) {
            ForEach([AppSection.agents, .automations, .machine]) { section in
                Button { router.go(section) } label: {
                    HStack(spacing: 14) {
                        SymbolTile(symbol: section.icon)
                        Text(section.title).font(.headline)
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .glass(radius: 20)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Processore, memoria e disco del computer, in un colpo d'occhio.
private struct Vitals: View {
    let status: PhoneStatusItem

    @Environment(Router.self) private var router

    private var values: [(label: String, value: Int, tint: Color)] {
        [("CPU", status.cpu, Neon.periwinkle), ("RAM", status.memory, Neon.lilac), ("DISCO", status.disk, Neon.orange)]
            .compactMap { label, value, tint in value.map { (label, $0, tint) } }
    }

    var body: some View {
        Button { router.go(.machine) } label: {
            HStack(spacing: 18) {
                ForEach(values, id: \.label) { item in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            Text(item.label).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                            Text("\(item.value)%").font(.subheadline.weight(.bold)).monospacedDigit()
                        }
                        .fixedSize()
                        Bar(value: Double(item.value) / 100, tint: AnyShapeStyle(item.tint), height: 3)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ComputerCopy.machine(status) ?? AppSection.machine.title)
    }
}

/// Il progetto da cui ripartire, con la sua copertina.
private struct ResumeCard: View {
    let project: PhoneProjectItem
    let session: SessionClient

    @Environment(Router.self) private var router
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        Group {
            if width == .compact {
                VStack(spacing: 0) {
                    ProjectCoverView(project: project, session: session, whole: true).frame(height: 170)
                    words
                }
            } else {
                HStack(spacing: 0) {
                    ProjectCoverView(project: project, session: session, whole: true).frame(width: 260)
                    words
                }
                .frame(minHeight: 250)
            }
        }
        .glass()
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 8) {
            Eyebrow(text: "Riprendi da qui")
            Text(project.name).font(.title.weight(.heavy)).lineLimit(2).minimumScaleFactor(0.8)
            if let line = CreationCopy.line(project, in: session.gallery) ?? ProjectCover.label(project, in: session.gallery) {
                Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            }
            Spacer(minLength: 10)
            ViewThatFits(in: .horizontal) {
                buttons(full: true)
                buttons(full: false)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func buttons(full: Bool) -> some View {
        HStack(spacing: 10) {
            Button { router.open(.project(project)) } label: {
                Label("Apri", systemImage: "arrow.right")
            }
            .buttonStyle(.neon(.warm))
            Button { router.open(.chats(project)) } label: {
                Label("Chat", systemImage: "bubble.left")
            }
            .buttonStyle(.neon(.quiet))
            if full {
                Button { router.open(.files(project, dir: "")) } label: {
                    Label("I tuoi file", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(.neon(.quiet))
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Niente progetti ancora: l'invito a farne uno.
struct InviteCard: View {
    let session: SessionClient

    @Environment(Router.self) private var router

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 14) {
                Text(BoardCopy.invite).font(.title.weight(.heavy))
                Button { router.open(.newProject) } label: {
                    Label(CreationCopy.title, systemImage: "plus")
                }
                .buttonStyle(.neon(.warm))
                .disabled(!session.isOpen)
            }
            Spacer(minLength: 0)
            Lei(pose: .hello, height: 210)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .glass(stroke: Neon.orange.opacity(0.6))
    }
}

/// Cosa succede adesso: chi lavora, quale modello risponde sul computer e
/// quale dentro l'iPad, i servizi.
private struct NowCard: View {
    let session: SessionClient
    let tablet: TabletChat

    @Environment(Router.self) private var router

    var body: some View {
        GlassSection(title: "Adesso", symbol: "bolt.fill") {
            VStack(alignment: .leading, spacing: 14) {
                if let status = session.status {
                    if status.agents.isEmpty {
                        row(ComputerCopy.core(status), "Nessun agente in coda", .agents) {
                            SymbolTile(symbol: status.busy ? "sparkles" : "moon.zzz.fill", tint: Neon.peach)
                        }
                    }
                    ForEach(status.agents.prefix(2), id: \.id) { agent in
                        row(agent.prompt.isEmpty ? "Un compito" : agent.prompt, BoardCopy.agent(agent), .agents) {
                            SymbolTile(symbol: "person.fill", tint: agent.running ? Neon.coral : Neon.lilac)
                        }
                    }
                    if let engine = status.engine {
                        row("Sul computer", ComputerCopy.engine(engine) ?? "", .models) {
                            ModelMark(model: engine.model)
                        }
                    }
                }
                if Router.hasTabletBrain { inside }
                if let services = session.status?.services, !services.isEmpty { dots(services) }
            }
        }
    }

    private var inside: some View {
        let ready = tablet.store.firstReady
        return row(TabletCopy.title, ready.map { "\($0.title) · pronto" } ?? "Nessun modello scaricato", .models) {
            ModelMark(model: ready?.title ?? "qwen3")
        }
    }

    private func row<Mark: View>(
        _ title: String, _ line: String, _ section: AppSection, @ViewBuilder mark: () -> Mark
    ) -> some View {
        Button { router.go(section) } label: {
            HStack(spacing: 12) {
                mark()
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).lineLimit(2)
                    if !line.isEmpty {
                        Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func dots(_ services: [(name: String, up: Bool?)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            GlassDivider()
            Flow(spacing: 12) {
                ForEach(Array(services.enumerated()), id: \.offset) { _, service in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(service.up == true ? Neon.green : .white.opacity(0.3))
                            .frame(width: 8, height: 8)
                        Text(service.name).font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(service.name), \(service.up == true ? "acceso" : "spento")")
                }
            }
        }
    }
}

/// Il campo in fondo alla Plancia: quello che si scrive apre una chat, col
/// computer o col modello dell'iPad.
private struct AskBar: View {
    let session: SessionClient
    let tablet: TabletChat

    @Environment(Router.self) private var router
    @State private var draft = ""
    @State private var sending = false

    /// Il modello dell'iPad risponde se è stato scelto, o se il computer non
    /// c'è.
    private var inside: TabletModel? {
        guard router.brain == .tablet || !session.isLinked else { return nil }
        return tablet.store.firstReady
    }

    var body: some View {
        MessageField(
            placeholder: BoardCopy.ask, draft: $draft, sending: sending,
            canSend: ChatCompose.cleaned(draft) != nil && !sending && (inside != nil || session.isOpen)
        ) {
            RoundButton(title: AppSection.voice.title, symbol: "mic") { router.go(.voice) }
        } send: {
            send()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .readableColumn(1000)
    }

    private func send() {
        guard let text = ChatCompose.cleaned(draft) else { return }
        if let model = inside {
            draft = ""
            tablet.ask(text, model)
            router.open(.tabletChat(model))
            return
        }
        sending = true
        Task {
            defer { sending = false }
            guard let chat = await session.newChat(in: nil), await session.send(chat, text: text) else { return }
            draft = ""
            router.open(.chat(OpenedChat(ref: chat, title: ChatCopy.newChat)))
        }
    }
}
#endif
