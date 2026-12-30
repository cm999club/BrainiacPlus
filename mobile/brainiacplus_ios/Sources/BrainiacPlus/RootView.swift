// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// La cornice dell'app: il Binario sotto il pollice su iPhone, a sinistra su
/// iPad; dentro, una pila di pagine per ogni sezione, ognuna con la sua Isola
/// in cima. I pannelli della barra si aprono qui, sopra a tutto.
struct RootView: View {
    @Bindable var client: LinkClient
    @Bindable var session: SessionClient
    let tablet: TabletChat
    let craft: CraftStore
    let router: Router

    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Con la tastiera aperta il Binario lascia il posto a quello che si
    /// scrive.
    @State private var isTyping = false

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let window = CGSize(
                width: proxy.size.width + insets.leading + insets.trailing,
                height: proxy.size.height + insets.top + insets.bottom)
            if width == .compact {
                compact(window: window, home: insets.bottom)
            } else {
                regular(window: window, page: proxy.size.width - Binario.width)
            }
        }
        .background { CosmicBackdrop() }
        .animation(reduceMotion ? nil : .snappy(duration: 0.26), value: router.panel)
        .environment(router)
        .preferredColorScheme(.dark)
        .tint(Neon.lilac)
        .modifier(SessionAlerts(session: session))
        .modifier(PairingAlert(client: client))
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            isTyping = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            isTyping = false
        }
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

    private func compact(window: CGSize, home: CGFloat) -> some View {
        // Dove c'è la barretta di casa il Binario le si avvicina.
        let foot: CGFloat = home > 20 ? -8 : 8
        let room = isTyping ? 0 : Binario.room + foot
        return ZStack(alignment: .bottom) {
            // Le schede di Apple tengono viva ogni sezione; la loro barra non
            // si vede, al suo posto c'è il Binario.
            TabView(selection: router.tab) {
                ForEach(AppSection.tabs) { section in
                    stack(section)
                        .toolbar(.hidden, for: .tabBar)
                        .tag(section)
                }
            }
            .environment(\.sky, SkyPlace(size: window))
            .environment(\.railRoom, room)
            .accessibilityHidden(router.panel != nil)
            panels(width: window.width, foot: isTyping ? 8 : room + 14)
            if !isTyping {
                Binario(axis: .horizontal, session: session, router: router)
                    .padding(.bottom, foot)
                    .opacity(isIslandOpen ? 0.45 : 1)
                    .transition(.opacity)
            }
        }
    }

    // MARK: - iPad

    private func regular(window: CGSize, page: CGFloat) -> some View {
        HStack(spacing: 0) {
            Binario(axis: .vertical, session: session, router: router)
                .ignoresSafeArea(.keyboard)
                .opacity(isIslandOpen ? 0.45 : 1)
            ZStack(alignment: .top) {
                stack(router.section)
                    .id(router.section)
                    .environment(\.sky, SkyPlace(size: window, origin: CGPoint(x: Binario.width, y: 0)))
                    .accessibilityHidden(router.panel != nil)
                panels(width: page, foot: 12)
            }
        }
    }

    // MARK: - I pannelli della barra

    private var isIslandOpen: Bool {
        if case .island? = router.panel { return true }
        return false
    }

    /// L'Isola si apre dov'è; il pannello del Core nasce accanto al Core.
    @ViewBuilder private func panels(width page: CGFloat, foot: CGFloat) -> some View {
        if let panel = router.panel {
            Neon.night.opacity(0.62)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { router.closePanel() }
                .accessibilityHidden(true)
                .transition(.opacity)
            switch panel {
            case .island(let head):
                IsolaSheet(head: head, session: session)
                    .frame(width: IsolaPlace.width(in: page))
                    .padding(.top, 4)
                    .padding(.bottom, foot)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.scale(scale: 0.97, anchor: .top).combined(with: .opacity))
            case .core:
                CoreSheet(session: session, tablet: tablet)
                    .frame(maxWidth: router.compact ? .infinity : 420)
                    .padding(.horizontal, router.compact ? 10 : 4)
                    // Con la tastiera aperta l'Isola resta scoperta: si tocca lì per chiudere.
                    .padding(.top, router.compact ? (isTyping ? 66 : 8) : 96)
                    .padding(.bottom, foot)
                    .frame(
                        maxWidth: .infinity, maxHeight: .infinity,
                        alignment: router.compact ? .bottom : .topLeading)
                    .transition(
                        .scale(scale: 0.94, anchor: router.compact ? .bottom : .topLeading)
                            .combined(with: .opacity))
            }
        }
    }

    // MARK: - Pagine

    private func stack(_ section: AppSection) -> some View {
        NavigationStack(path: router.path(of: section)) {
            root(section)
                .environment(\.pageIsRoot, true)
                .modifier(AboveRail())
                .navigationDestination(for: Route.self) { page($0).modifier(AboveRail()) }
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
        case .brand(let project): BrandView(project: project, session: session)
        case .brandPicture(let project, let file):
            BrandPictureView(project: project, file: file, session: session)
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

/// Com'è il collegamento col computer, in una riga che porta alla sua
/// pagina.
struct LinkStatusButton: View {
    let session: SessionClient
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "desktopcomputer").foregroundStyle(Neon.lilac)
                Text(label).font(.subheadline.weight(.semibold)).lineLimit(2)
                Spacer(minLength: 0)
                Circle().fill(tint).frame(width: 9, height: 9)
            }
            .frame(minHeight: 44)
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

/// Il posto del Binario in fondo a ogni pagina di iPhone: quello che scorre
/// gli passa sotto e sfuma nella notte.
private struct AboveRail: ViewModifier {
    @Environment(\.railRoom) private var room

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if room > 0 {
                    Color.clear
                        .frame(height: room)
                        .background {
                            LinearGradient(
                                colors: [Neon.night.opacity(0), Neon.night.opacity(0.9), Neon.night],
                                startPoint: .top, endPoint: .bottom)
                                .ignoresSafeArea(edges: .bottom)
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .toolbar(.hidden, for: .tabBar)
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
