// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// La cornice dell'app: la barra di vetro con «lei» su un iPad largo, le
/// sezioni in alto su un iPad in verticale, le schede di Apple in basso su
/// iPhone. Dentro, una pila di pagine per ogni sezione.
struct RootView: View {
    @Bindable var client: LinkClient
    @Bindable var session: SessionClient
    let tablet: TabletChat
    let craft: CraftStore
    let router: Router

    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scene

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let window = CGSize(
                width: proxy.size.width + insets.leading + insets.trailing,
                height: proxy.size.height + insets.top + insets.bottom)
            if width == .compact {
                tabs.environment(\.sky, SkyPlace(size: window))
            } else {
                regular(proxy.size, window: window, top: insets.top)
            }
        }
        .background { CosmicBackdrop() }
        .environment(router)
        .preferredColorScheme(.dark)
        .tint(Neon.lilac)
        .modifier(SessionAlerts(session: session))
        .modifier(PairingAlert(client: client))
        .onChange(of: width, initial: true) { router.fit(compact: width == .compact) }
        .onChange(of: scene, initial: true) {
            switch scene {
            case .active: session.attach()
            case .background: session.detach()
            default: break
            }
        }
        // Un altro computer, o nessuno: quello di prima non si vede più.
        .onChange(of: session.store.saved?.deviceId) { session.relink() }
    }

    // MARK: - iPhone

    private var tabs: some View {
        TabView(selection: router.tab) {
            ForEach(AppSection.tabs) { section in
                stack(section)
                    .tabItem { Label(section.title, systemImage: section.icon) }
                    .badge(section == .dashboard ? session.interactions.count : 0)
                    .tag(section)
            }
        }
    }

    // MARK: - iPad

    private func regular(_ size: CGSize, window: CGSize, top: CGFloat) -> some View {
        let beside = size.width >= 1000 && size.width > size.height
        let layout = beside ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        let origin = beside
            ? CGPoint(x: Sidebar.width, y: 0)
            : CGPoint(x: 0, y: top + TopBar.height)
        return layout {
            if beside {
                Sidebar(session: session, tablet: tablet, router: router, height: size.height)
            } else {
                TopBar(session: session, router: router)
            }
            stack(router.section)
                .id(router.section)
                .environment(\.sky, SkyPlace(size: window, origin: origin))
                .environment(\.sheIsBeside, beside && Sidebar.hasRoomForHer(size.height))
        }
    }

    // MARK: - Pagine

    private func stack(_ section: AppSection) -> some View {
        NavigationStack(path: router.path(of: section)) {
            root(section)
                .environment(\.pageIsRoot, true)
                .navigationDestination(for: Route.self) { page($0) }
        }
    }

    @ViewBuilder private func root(_ section: AppSection) -> some View {
        switch section {
        case .dashboard: DashboardView(session: session, client: client, tablet: tablet)
        case .projects: ProjectsView(session: session, tablet: tablet)
        case .chat: ChatHomeView(session: session, tablet: tablet)
        case .agents: AgentsView(session: session)
        case .automations: AutomationsView(session: session)
        case .models: ModelsView(session: session, tablet: tablet)
        case .apps: CraftAppsView(store: craft)
        case .machine: MachineView(session: session)
        case .voice: VoiceView(client: client)
        }
    }

    @ViewBuilder private func page(_ route: Route) -> some View {
        switch route {
        case .section(let section): root(section)
        case .newProject: NewProjectView(session: session)
        case .idea(let outcome, let about): NewProjectIdeaView(outcome: outcome, about: about, session: session)
        case .project(let project): ProjectView(project: project, session: session)
        case .files(let project, let dir): FilesView(project: project, dir: dir, session: session)
        case .file(let project, let path): FileView(project: project, path: path, session: session)
        case .thread(let project, let id, let title):
            ThreadView(project: project, id: id, title: title, session: session)
        case .skills(let project): SkillsView(project: project, session: session)
        case .identity(let project): IdentityView(project: project, session: session)
        case .chats(let project): ChatsListView(project: project, session: session)
        case .chat(let chat): ChatView(chat: chat.ref, title: chat.title, draft: chat.draft, session: session)
        case .tabletChat(let model): TabletChatView(chat: tablet, model: model)
        case .newTabletProject: NewTabletProjectView(store: tablet.projects)
        case .tabletProject(let project): TabletProjectView(project: project, chat: tablet)
        case .tabletFolder(let project, let dir): TabletFolderView(project: project, dir: dir)
        case .tabletFile(let project, let path): TabletFileView(project: project, path: path)
        case .tabletWork(let project, let model): TabletChatView(chat: tablet, model: model, project: project)
        case .newAutomation: NewAutomationView(session: session)
        case .link: LinkView(client: client)
        case .licences: LicencesView()
        }
    }
}

// MARK: - La barra accanto

/// La barra di vetro: le sezioni, «lei», chi risponde e il collegamento.
private struct Sidebar: View {
    let session: SessionClient
    let tablet: TabletChat
    @Bindable var router: Router
    let height: CGFloat

    /// Tutto lo spazio che prende, margine compreso.
    static let width: CGFloat = 268

    /// Su una finestra bassa «lei» lascia il posto alle sezioni.
    static func hasRoomForHer(_ height: CGFloat) -> Bool { height >= 720 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Brand().padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 14)
            VStack(spacing: 2) {
                ForEach(AppSection.here) { section in
                    SidebarRow(
                        section: section, selected: router.section == section,
                        badge: section == .agents ? session.interactions.count : 0
                    ) { router.go(section) }
                }
            }
            Spacer(minLength: 8)
            // «Lei» prende lo spazio che resta sotto le sezioni.
            if Self.hasRoomForHer(height) {
                VStack(spacing: 10) {
                    Bubble(text: BoardCopy.said(session.status, waiting: session.interactions.count))
                    Lei(pose: pose, height: min(300, height - 620))
                }
                .frame(maxWidth: .infinity)
                Spacer(minLength: 8)
            }
            VStack(alignment: .leading, spacing: 10) {
                if Router.hasTabletBrain {
                    Eyebrow(text: "Chi risponde").padding(.horizontal, 8)
                    GlassPicker(options: [(Brain.computer, "Computer"), (.tablet, "Questo iPad")], selection: $router.brain)
                }
                LinkStatusButton(session: session) { router.open(.link) }
            }
        }
        .padding(12)
        .glass(radius: 30)
        .padding(.leading, 12)
        .padding(.vertical, 8)
        .frame(width: Self.width - 4)
        .padding(.trailing, 4)
    }

    /// Capelli lunghi mentre conversa o lavora, corti quando ti accoglie.
    private var pose: Lei.Pose {
        if session.status?.busy == true { return .thinking }
        return router.section == .chat ? .talking : .hello
    }
}

private struct SidebarRow: View {
    let section: AppSection
    let selected: Bool
    let badge: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: section.icon)
                    .symbolVariant(selected ? .fill : .none)
                    .foregroundStyle(selected ? .white : Neon.lilac)
                    .frame(width: 26)
                Text(section.title).fontWeight(selected ? .bold : .medium)
                Spacer(minLength: 4)
                if badge > 0 {
                    Text("\(badge)")
                        .font(.caption.weight(.bold))
                        .frame(minWidth: 22, minHeight: 22)
                        .background(Neon.coral, in: Capsule())
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background {
                if selected { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Neon.cool) }
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(badge > 0 ? "\(section.title), \(badge) in attesa" : section.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Com'è il collegamento col computer, in una riga che porta alla sua
/// pagina.
struct LinkStatusButton: View {
    let session: SessionClient
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Circle().fill(tint).frame(width: 9, height: 9)
                Text(label).font(.subheadline).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Apre il collegamento al computer")
    }

    private var tint: Color {
        switch session.state {
        case .open: return Neon.green
        case .idle, .connecting: return Neon.amber
        case .failed(_, let retrying): return retrying ? Neon.amber : .white.opacity(0.4)
        }
    }

    private var label: String {
        guard session.isLinked else { return "Collega il computer" }
        switch session.state {
        case .open: return "Computer collegato"
        case .idle, .connecting: return "Mi collego…"
        case .failed(_, let retrying): return retrying ? "Riprovo…" : "Computer non raggiunto"
        }
    }
}

// MARK: - La barra in alto

/// iPad in verticale: le sezioni di tutti i giorni in una pillola, le altre
/// come icone.
private struct TopBar: View {
    let session: SessionClient
    let router: Router

    static let height: CGFloat = 68

    private static let pill: [AppSection] = [.dashboard, .projects, .chat, .agents, .models]
    private static let icons: [AppSection] = [.automations, .apps, .machine, .voice].filter(AppSection.here.contains)

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(nameShown: true, tight: false)
            row(nameShown: false, tight: false)
            row(nameShown: false, tight: true)
            ScrollView(.horizontal, showsIndicators: false) { row(nameShown: false, tight: true) }
        }
        .padding(.horizontal, 24)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
    }

    private func row(nameShown: Bool, tight: Bool) -> some View {
        HStack(spacing: tight ? 8 : 14) {
            Brand(nameShown: nameShown)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                ForEach(Self.pill) { section in item(section, tight: tight) }
            }
            .padding(4)
            .glass(radius: 26)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                ForEach(Self.icons) { section in
                    RoundButton(
                        title: section.title, symbol: section.icon, selected: router.section == section
                    ) { router.go(section) }
                }
            }
        }
    }

    private func item(_ section: AppSection, tight: Bool) -> some View {
        let selected = router.section == section
        let waiting = section == .agents ? session.interactions.count : 0
        return Button { router.go(section) } label: {
            HStack(spacing: 6) {
                Text(section.title).fontWeight(selected ? .bold : .medium).lineLimit(1).fixedSize()
                if waiting > 0 {
                    Circle().fill(Neon.coral).frame(width: 8, height: 8)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, tight ? 11 : 16)
            .frame(minHeight: 44)
            .background { if selected { Capsule().fill(Neon.cool) } }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(waiting > 0 ? "\(section.title), \(waiting) in attesa" : section.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Avvisi di tutta l'app

/// Il no del computer a una richiesta della persona, su qualunque pagina.
private struct SessionAlerts: ViewModifier {
    @Bindable var session: SessionClient

    func body(content: Content) -> some View {
        content.alert(
            "Il computer ha detto no",
            isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } })
        ) {
            Button("OK", role: .cancel) { session.notice = nil }
        } message: {
            Text(session.notice ?? "")
        }
    }
}

/// Un link di collegamento arrivato da fuori: si chiede prima di usarlo.
private struct PairingAlert: ViewModifier {
    @Bindable var client: LinkClient

    func body(content: Content) -> some View {
        content.alert(
            "Collegare questo \(ThisDevice.name)?",
            isPresented: Binding(get: { client.pendingLink != nil }, set: { if !$0 { client.dismissPending() } })
        ) {
            Button("Collega") { client.acceptPending() }
            Button("Ignora", role: .cancel) { client.dismissPending() }
        } message: {
            Text(LinkCopy.confirmLink(client.pendingLink?.host ?? ""))
        }
    }
}

// MARK: - Com'è il collegamento, dentro le pagine

/// Quando il computer non risponde: il motivo e «Riprova», o l'invito a
/// collegarne uno. Col collegamento aperto non c'è.
struct LinkCard: View {
    let session: SessionClient

    @Environment(Router.self) private var router

    var body: some View {
        if !session.isLinked {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    SymbolTile(symbol: "desktopcomputer", tint: Neon.peach, size: 48)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(BoardCopy.linkTitle).font(.title3.bold())
                        Text(BoardCopy.linkWhy).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button { router.open(.link) } label: {
                    Label("Inquadra il QR del computer", systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(.neon(.warm))
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(stroke: Neon.orange.opacity(0.5))
        } else {
            switch session.state {
            case .open:
                EmptyView()
            case .idle:
                waiting("Mi collego al computer…")
            case .connecting(let toward):
                waiting("Mi collego \(toward)…")
            case .failed(let reason, let retrying):
                VStack(alignment: .leading, spacing: 12) {
                    Warning(text: reason)
                    if !retrying {
                        Button("Riprova") { session.retry() }.buttonStyle(.neon(.violet))
                    }
                }
            }
        }
    }

    private func waiting(_ text: String) -> some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// Una lettura dal computer: l'attesa, il motivo se non arriva, il contenuto.
struct LiveContent<Value, Content: View>: View {
    let live: Live<Value>
    @ViewBuilder let content: (Value) -> Content

    var body: some View {
        if let value = live.value {
            content(value)
        } else if let failure = live.failure {
            VStack(alignment: .leading, spacing: 12) {
                Warning(text: failure)
                Button("Riprova") { Task { await live.refresh() } }.buttonStyle(.neon(.quiet, .small))
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
        }
    }
}
#endif
