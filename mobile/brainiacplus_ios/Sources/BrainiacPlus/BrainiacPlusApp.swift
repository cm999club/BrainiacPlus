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

    init() {
        let store = LinkStore()
        _client = State(initialValue: LinkClient(store: store))
        let session = SessionClient(store: store)
        #if DEBUG
        Demo.fill(session)
        #endif
        _session = State(initialValue: session)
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
        }
    }

    @ViewBuilder private var root: some View {
        #if DEBUG
        RootView(client: client, session: session, section: Demo.section)
            .task { Demo.rotate() }
        #else
        RootView(client: client, session: session)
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
