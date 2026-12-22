// NON VERIFICATO: questo target usa SwiftUI/UIKit/AVFoundation e si compila
// solo con l'SDK iOS (`xtool setup`). Su Linux `#if canImport(UIKit)` lo
// lascia vuoto; il protocollo vero è in BrainiacLink, testato con `swift test`.
#if canImport(UIKit)
import BrainiacLink
import SwiftUI
import UIKit

@main
struct BrainiacPlusApp: App {
    @State private var client: LinkClient
    @State private var session: SessionClient
    @State private var tablet: TabletChat
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let store = LinkStore()
        _client = State(initialValue: LinkClient(store: store))
        let session = SessionClient(store: store)
        #if DEBUG
        Demo.fill(session)
        #endif
        _session = State(initialValue: session)
        let tablet = TabletChat()
        #if DEBUG
        Demo.fill(tablet)
        #endif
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
                    if AppSection.here.contains(.tablet) { await tablet.store.start() }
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

    @ViewBuilder private var root: some View {
        #if DEBUG
        RootView(client: client, session: session, tablet: tablet, section: Demo.section)
            .task { Demo.rotate() }
        #else
        RootView(client: client, session: session, tablet: tablet)
        #endif
    }
}

#if DEBUG
/// Le schermate con dati d'esempio per le foto della CI: le accende solo la
/// variabile `BRAINIAC_DEMO` (JSON) al lancio nel Simulatore.
@MainActor
private enum Demo {
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }

    static var section: AppSection {
        environment["BRAINIAC_DEMO_SECTION"].flatMap(AppSection.init) ?? .voice
    }

    static func fill(_ session: SessionClient) {
        guard let text = environment["BRAINIAC_DEMO"],
              let answers = try? JSONDecoder().decode(LinkJSON.self, from: Data(text.utf8))
        else { return }
        session.showDemo(answers)
    }

    /// Un modello pronto e uno a metà, su un iPad da 16 GB.
    static func fill(_ tablet: TabletChat) {
        guard environment["BRAINIAC_DEMO"] != nil else { return }
        tablet.store.showDemo(
            [TabletModel.all[0].id: .ready, TabletModel.all[1].id: .downloading(1_300_000_000)],
            memory: 11_000_000_000)
        if environment["BRAINIAC_DEMO_CHAT"] != nil {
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
    }

    /// `simctl` non sa girare lo schermo: lo chiede l'app.
    static func rotate() {
        guard environment["BRAINIAC_DEMO_LANDSCAPE"] != nil else { return }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
        }
    }
}
#endif
#endif
