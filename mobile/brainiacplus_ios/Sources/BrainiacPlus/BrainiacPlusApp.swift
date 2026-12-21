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
        _session = State(initialValue: SessionClient(store: store))
    }

    var body: some Scene {
        WindowGroup {
            // Voce: parlare al Core. Computer: guardare il PC e rispondere
            // alle sue domande (sessione dati, come la Home di Android).
            TabView {
                ContentView(client: client)
                    .tabItem { Label("Voce", systemImage: "mic") }
                ComputerView(session: session)
                    .tabItem { Label("Computer", systemImage: "desktopcomputer") }
            }
            // Il QR letto dalla Fotocamera di sistema apre l'app qui,
            // con indirizzo e invito già dentro. Ma lo stesso link può
            // arrivare da una pagina web: si chiede prima di collegarsi.
            .onOpenURL { url in
                client.offer(rawLink: url.absoluteString)
            }
        }
    }
}
#endif
