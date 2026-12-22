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
            .modifier(Demo.Sideways())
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
            } else {
                content
            }
        }
    }
}
#endif
#endif
