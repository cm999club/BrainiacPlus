// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// Le sezioni dell'app.
enum AppSection: String, CaseIterable, Identifiable {
    /// Parlare al Core.
    case voice
    /// Guardare il PC, rispondere alle sue domande, le chat.
    case computer
    /// Gestire i modelli AI del PC.
    case models

    var id: String { rawValue }

    var title: String {
        switch self {
        case .voice: return "Voce"
        case .computer: return "Computer"
        case .models: return "Modelli"
        }
    }

    var icon: String {
        switch self {
        case .voice: return "mic"
        case .computer: return "desktopcomputer"
        case .models: return "cpu"
        }
    }
}

/// Barra laterale dove c'è spazio (iPad a tutto schermo), schede in basso
/// su iPhone e su un iPad in finestra stretta. La sezione scelta resta
/// quando la finestra cambia misura.
struct RootView: View {
    let client: LinkClient
    let session: SessionClient

    @State private var section: AppSection
    @Environment(\.horizontalSizeClass) private var width

    init(client: LinkClient, session: SessionClient, section: AppSection = .voice) {
        self.client = client
        self.session = session
        _section = State(initialValue: section)
    }

    var body: some View {
        if width == .regular {
            NavigationSplitView {
                List(selection: Binding(get: { section }, set: { section = $0 ?? section })) {
                    ForEach(AppSection.allCases) { item in
                        Label(item.title, systemImage: item.icon).tag(item)
                    }
                }
                .navigationTitle("BrainiacPlus")
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 300)
            } detail: {
                content(section)
            }
            // In verticale la barra resta accanto al contenuto invece di
            // coprirlo: le sezioni sono tre e devono vedersi.
            .navigationSplitViewStyle(.balanced)
        } else {
            TabView(selection: $section) {
                ForEach(AppSection.allCases) { item in
                    content(item)
                        .tabItem { Label(item.title, systemImage: item.icon) }
                        .tag(item)
                }
            }
        }
    }

    @ViewBuilder private func content(_ section: AppSection) -> some View {
        switch section {
        case .voice: ContentView(client: client)
        case .computer: ComputerView(session: session)
        case .models: ModelsView(session: session)
        }
    }
}

extension View {
    /// Su uno schermo largo il testo non corre da un bordo all'altro: la
    /// colonna si ferma a [width] e sta al centro.
    func readableColumn(_ width: CGFloat = 640) -> some View {
        frame(maxWidth: width).frame(maxWidth: .infinity)
    }

    /// Il no del computer a una richiesta della persona.
    func sessionNotice(_ session: SessionClient) -> some View {
        alert(
            "Il computer ha detto no",
            isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } })
        ) {
            Button("OK", role: .cancel) { session.notice = nil }
        } message: {
            Text(session.notice ?? "")
        }
    }
}

/// Com'è il collegamento, quando non è aperto.
struct SessionStateSection: View {
    let session: SessionClient

    var body: some View {
        switch session.state {
        case .open:
            EmptyView()
        case .idle:
            Section { ProgressView() }
        case .connecting(let toward):
            Section { Label("Mi collego \(toward)…", systemImage: "antenna.radiowaves.left.and.right") }
        case .failed(let reason, let retrying):
            Section {
                Text(reason)
                if !retrying {
                    Button("Riprova") { session.retry() }
                }
            }
        }
    }
}
#endif
