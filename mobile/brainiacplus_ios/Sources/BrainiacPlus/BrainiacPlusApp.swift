// NON VERIFICATO: questo target usa SwiftUI/UIKit/AVFoundation e si compila
// solo con l'SDK iOS (`xtool setup`). Su Linux `#if canImport(UIKit)` lo
// lascia vuoto; il protocollo vero è in BrainiacLink, testato con `swift test`.
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

@main
struct BrainiacPlusApp: App {
    @State private var client: LinkClient
    @State private var session: SessionClient
    @State private var tablet: TabletChat
    @State private var craft = CraftStore()
    @State private var router: Router
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let store = LinkStore()
        _client = State(initialValue: LinkClient(store: store))
        let session = SessionClient(store: store)
        let tablet = TabletChat()
        #if DEBUG
        Demo.fill(session, store)
        Demo.fill(tablet)
        _router = State(initialValue: Router(section: Demo.section))
        #else
        _router = State(initialValue: Router())
        #endif
        _session = State(initialValue: session)
        _tablet = State(initialValue: tablet)
    }

    var body: some Scene {
        WindowGroup {
            root
                // Il QR letto dalla Fotocamera di sistema apre l'app qui,
                // con indirizzo e invito già dentro. Ma lo stesso link può
                // arrivare da una pagina web: si chiede prima di collegarsi.
                .onOpenURL { url in
                    client.offer(rawLink: url.absoluteString)
                }
                .task {
                    if Router.hasTabletBrain { await tablet.store.start() }
                }
                // Fuori dal primo piano iOS vieta la GPU, e il motore
                // cadrebbe con tutta l'app: ci si ferma prima.
                .onChange(of: scenePhase) {
                    if scenePhase != .active { tablet.stop() }
                }
        }
        // iOS riapre l'app quando uno scaricamento finisce.
        .backgroundTask(.urlSession(TabletModelStore.sessionId)) {
            await tablet.store.start()
        }
    }

    private var root: some View {
        RootView(client: client, session: session, tablet: tablet, craft: craft, router: router)
            #if DEBUG
            .modifier(Demo.Sideways())
            .task { await Demo.open(router, session, tablet) }
            #endif
    }
}

#if DEBUG
/// Le schermate con dati d'esempio per le foto della CI: le accendono solo
/// le variabili `BRAINIAC_DEMO…` al lancio nel Simulatore (`tool/screens.sh`).
@MainActor
private enum Demo {
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }

    static var section: AppSection {
        environment["BRAINIAC_DEMO_SECTION"].flatMap(AppSection.init) ?? .dashboard
    }

    /// Le risposte del computer, metodo per metodo (`tool/demo.json`).
    static func fill(_ session: SessionClient, _ store: LinkStore) {
        guard let text = environment["BRAINIAC_DEMO"],
              let answers = try? JSONDecoder().decode(LinkJSON.self, from: Data(text.utf8))
        else { return }
        store.showDemo(SavedLink(
            host: "192.168.1.20", port: 9465, candidates: [], deviceId: "demo", token: "demo",
            desktopName: "studio", fingerprint: String(repeating: "a", count: Fingerprint.length)))
        session.showDemo(answers)
    }

    /// Un modello pronto e uno a metà, su un iPad da 16 GB.
    static func fill(_ tablet: TabletChat) {
        guard environment["BRAINIAC_DEMO_SECTION"] != nil else { return }
        tablet.store.showDemo(
            [TabletModel.all[0].id: .ready, TabletModel.all[1].id: .downloading(1_300_000_000)],
            memory: 11_000_000_000)
        if environment["BRAINIAC_DEMO_ROUTE"]?.hasPrefix("tablet-project") == true {
            tablet.showDemo(
                TabletModel.all[0],
                messages: [
                    PhoneChatMessage(id: "1", role: "user", content: "Metti il tram 28 nel programma"),
                    PhoneChatMessage(id: "2", role: "assistant", content: "Fatto: il tram 28 è nel primo giorno."),
                ],
                project: tablet.projects.showDemo(),
                steps: ["2": [
                    TabletStep(label: "Leggo appunti/primo-giorno.md", changes: false, ok: true),
                    TabletStep(label: "Cambio programma.md", changes: true, ok: true),
                ]])
        }
        guard environment["BRAINIAC_DEMO_ROUTE"] == "tablet-chat" else { return }
        tablet.showDemo(
            TabletModel.all[0],
            messages: [
                PhoneChatMessage(id: "1", role: "user", content: "Mi aiuti a scrivere un invito per la cena di sabato?"),
                PhoneChatMessage(
                    id: "2", role: "assistant",
                    content: "Certo! Ecco una proposta:\n\n**Sabato sera si cena da me.** Vi aspetto alle 20:30, "
                        + "porto in tavola qualcosa di semplice e buono. Fatemi sapere se ci siete."),
            ])
    }

    /// Apre la pagina chiesta, appena le risposte d'esempio sono lette.
    static func open(_ router: Router, _ session: SessionClient, _ tablet: TabletChat) async {
        let wanted = environment["BRAINIAC_DEMO_ROUTE"]
        let bar = environment["BRAINIAC_DEMO_BAR"]
        guard wanted != nil || bar != nil else { return }
        while session.isLinked && (session.gallery == nil || session.projects.isEmpty) {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        }
        for route in wanted.map({ routes($0, session, tablet) }) ?? [] { router.open(route) }
        // La barra aperta: l'Isola, o il pannello del Core.
        switch bar {
        case "island":
            router.toggleIsland(IsolaHead(
                title: router.project?.name ?? router.section.title,
                subtitle: router.project == nil
                    ? BoardCopy.headline(session.status, waiting: session.interactions.count) : nil,
                canGoBack: router.project != nil))
        case "core": router.toggleCore()
        default: break
        }
    }

    private static func routes(_ wanted: String, _ session: SessionClient, _ tablet: TabletChat) -> [Route] {
        switch wanted {
        case "new": return [.newProject]
        case "link": return [.link]
        case "tablet-chat": return [.tabletChat(TabletModel.all[0])]
        case "new-automation": return [.newAutomation]
        case "tablet-project", "tablet-project-file", "tablet-project-chat":
            guard let project = tablet.project else { return [] }
            if wanted.hasSuffix("file") { return [.tabletProject(project), .tabletFile(project, path: "programma.md")] }
            if wanted.hasSuffix("chat") { return [.tabletProject(project), .tabletWork(project, TabletModel.all[0])] }
            return [.tabletProject(project)]
        default: break
        }
        guard let project = session.projects.first else { return [] }
        switch wanted {
        case "idea":
            guard let reel = session.gallery?.outcome("reel") else { return [] }
            return [.newProject, .idea(reel, about: "Un reel su come faccio il pane in casa")]
        case "project": return [.project(project)]
        case "files": return [.project(project), .files(project, dir: "")]
        case "file": return [.project(project), .file(project, path: "brief.md")]
        case "thread": return [.project(project), .thread(project, id: "t-1", title: "Copertina del reel")]
        case "brand", "brand-colours", "brand-fonts", "brand-logo", "brand-graphics":
            return [.project(project), .brand(project)]
        case "skills": return [.project(project), .skills(project)]
        case "chats": return [.chats(project)]
        case "chat":
            let ref = PhoneChatRef(project: project.path, sessionId: "c1")
            return [.chat(OpenedChat(ref: ref, title: "Il gancio dei primi tre secondi"))]
        default: return []
        }
    }

    /// `simctl` non sa girare lo schermo e iPadOS ignora un'app che lo
    /// chiede: per la foto si dispone la schermata larga e la si gira.
    struct Sideways: ViewModifier {
        func body(content: Content) -> some View {
            if Demo.environment["BRAINIAC_DEMO_LANDSCAPE"] != nil {
                GeometryReader { proxy in
                    content
                        .frame(width: proxy.size.height, height: proxy.size.width)
                        .rotationEffect(.degrees(90))
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
                .background { CosmicBackdrop() }
            } else {
                content
            }
        }
    }
}
#endif
#endif
