// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI
import UIKit

/// Quello che l'Isola scrive in cima a una pagina.
struct IsolaHead: Equatable {
    let title: String
    var subtitle: String?
    /// C'è una pagina prima di questa.
    var canGoBack = false
}

/// L'Isola: dove si è e cosa si può fare qui. Un tocco la apre su progetti e
/// sezioni.
struct Isola<Extra: View>: View {
    let head: IsolaHead
    var actions: [PageAction] = []
    var isOpen = false
    /// Quello che una pagina aggiunge prima dei comandi.
    @ViewBuilder var extra: Extra

    @Environment(Router.self) private var router

    static var height: CGFloat { 56 }

    var body: some View {
        HStack(spacing: 4) {
            if head.canGoBack {
                Button { router.back() } label: { symbol("chevron.left", tint: .white) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Indietro")
            }
            Button { router.toggleIsland(head) } label: { words }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("island")
                .accessibilityHint(isOpen ? "Chiude l'Isola" : "Apre l'Isola: cerca, progetti e sezioni")
            if !isOpen {
                extra
                ForEach(actions) { action($0) }
            }
            Button { router.toggleIsland(head) } label: {
                symbol(isOpen ? "chevron.up" : "chevron.down", tint: Neon.peach)
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
        .padding(6)
        .frame(height: Self.height)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(head.title).font(.headline.weight(.bold))
            if let subtitle = head.subtitle {
                Text(subtitle).font(.footnote).foregroundStyle(.white.opacity(0.74)).minimumScaleFactor(0.85)
            }
        }
        .lineLimit(1)
        .multilineTextAlignment(.leading)
        .padding(.leading, head.canGoBack ? 2 : 12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func symbol(_ name: String, tint: Color) -> some View {
        Image(systemName: name)
            .font(.body.weight(.bold))
            .foregroundStyle(tint)
            .frame(width: 40, height: 44)
            .contentShape(Rectangle())
    }

    private func action(_ action: PageAction) -> some View {
        Button(action: action.run) {
            Image(systemName: action.symbol)
                .font(.body.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(action.fill)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(action.disabled ? 0.45 : 1)
        .disabled(action.disabled)
        .accessibilityLabel(action.title)
    }
}

extension View {
    /// Mette l'Isola in cima a una pagina, al posto della barra di Apple. Il
    /// gesto dal bordo per tornare indietro resta.
    func isola<Extra: View, Accessory: View>(
        _ title: String, subtitle: String? = nil, actions: [PageAction] = [], locked: Bool = false,
        @ViewBuilder accessory: () -> Accessory = { EmptyView() },
        @ViewBuilder extra: () -> Extra = { EmptyView() }
    ) -> some View {
        modifier(IsolaOnTop(
            title: title, subtitle: subtitle, actions: actions, locked: locked,
            accessory: accessory(), extra: extra()))
    }
}

/// Le misure dell'Isola, uguali da chiusa e da aperta.
enum IsolaPlace {
    /// Da questa larghezza i comandi della pagina le stanno accanto, scritti
    /// per intero.
    static let wide: CGFloat = 1060

    static func width(in page: CGFloat) -> CGFloat {
        page >= wide ? 440 : max(0, min(620, page - 20))
    }
}

private struct IsolaOnTop<Accessory: View, Extra: View>: ViewModifier {
    let title: String
    let subtitle: String?
    let actions: [PageAction]
    /// Indietro non si torna: il computer sta già lavorando.
    let locked: Bool
    let accessory: Accessory
    let extra: Extra

    @Environment(\.pageIsRoot) private var isRoot
    @Environment(Router.self) private var router
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                bar
                    .padding(.top, 4)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity)
                    .background { fade }
            }
            .readWidth($width)
            .toolbar(.hidden, for: .navigationBar)
            .background { SwipeBack(enabled: !isRoot && !locked, back: { router.back() }).accessibilityHidden(true) }
    }

    private var island: some View {
        Isola(
            head: IsolaHead(title: title, subtitle: subtitle, canGoBack: !isRoot && !locked),
            actions: width >= IsolaPlace.wide ? [] : actions
        ) { extra }
        .lens()
        .frame(width: IsolaPlace.width(in: width))
    }

    @ViewBuilder private var bar: some View {
        if width >= IsolaPlace.wide {
            ZStack {
                HStack(spacing: 12) {
                    accessory
                    Spacer(minLength: 0)
                    ForEach(actions) { action in
                        Button(action: action.run) { Label(action.title, systemImage: action.symbol) }
                            .buttonStyle(.neon(action.kind))
                            .disabled(action.disabled)
                    }
                }
                .padding(.horizontal, 24)
                island
            }
        } else {
            island
        }
    }

    /// Quello che scorre sotto l'Isola si spegne prima di arrivare all'ora e
    /// alla batteria.
    private var fade: some View {
        LinearGradient(
            stops: [
                .init(color: Neon.deep, location: 0),
                .init(color: Neon.deep.opacity(0.9), location: 0.55),
                .init(color: Neon.deep.opacity(0), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
    }
}

/// Senza la barra di Apple il gesto dal bordo sinistro si spegne: qui si
/// riaccende, pagina per pagina. Sull'iPad il bordo dello schermo è del
/// Binario, quindi lì il gesto parte dal bordo della pagina.
private struct SwipeBack: UIViewControllerRepresentable {
    let enabled: Bool
    let back: () -> Void

    func makeUIViewController(context: Context) -> Holder { Holder() }

    func updateUIViewController(_ holder: Holder, context: Context) {
        holder.enabled = enabled
        holder.back = back
        holder.apply()
    }

    final class Holder: UIViewController, UIGestureRecognizerDelegate {
        /// Quanto è larga la striscia da cui parte il gesto sull'iPad, e
        /// quanta strada deve fare il dito.
        static let edge: CGFloat = 44
        static let reach: CGFloat = 90

        var enabled = false
        var back: () -> Void = {}
        private lazy var pageSwipe: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(swiped))
            pan.delegate = self
            return pan
        }()

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }

        func apply() {
            // Solo la pagina che si vede comanda il gesto.
            guard viewIfLoaded?.window != nil else { return }
            if traitCollection.userInterfaceIdiom == .pad {
                if pageSwipe.view == nil { page?.view.addGestureRecognizer(pageSwipe) }
                pageSwipe.isEnabled = enabled
            } else if let gesture = navigationController?.interactivePopGestureRecognizer {
                gesture.delegate = self
                gesture.isEnabled = enabled
            }
        }

        /// La pagina intera: chi, salendo, sta direttamente nella pila.
        private var page: UIViewController? {
            var controller: UIViewController? = self
            while let current = controller, !(current.parent is UINavigationController) {
                controller = current.parent
            }
            return controller
        }

        @objc private func swiped(_ pan: UIPanGestureRecognizer) {
            guard pan.state == .ended, enabled, pan.translation(in: pan.view).x > Self.reach else { return }
            back()
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard gesture === pageSwipe else {
                return enabled && (navigationController?.viewControllers.count ?? 0) > 1
            }
            // `location` è dove sta il dito adesso: la partenza è quella meno
            // la strada già fatta.
            let start = pageSwipe.location(in: pageSwipe.view).x - pageSwipe.translation(in: pageSwipe.view).x
            let speed = pageSwipe.velocity(in: pageSwipe.view)
            return enabled && start < Self.edge && speed.x > abs(speed.y)
        }

        /// Chi scorre una lista continua a scorrerla: i due gesti convivono.
        func gestureRecognizer(
            _ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            gesture === pageSwipe
        }
    }
}

// MARK: - L'Isola aperta

/// L'Isola che si è aperta: cerca, i progetti da riaprire, le altre sezioni,
/// il computer collegato.
struct IsolaSheet: View {
    let head: IsolaHead
    let session: SessionClient

    @Environment(Router.self) private var router
    @State private var search = ""

    var body: some View {
        VStack(spacing: 0) {
            Isola(head: head, isOpen: true) { EmptyView() }
            FittingScroll {
                VStack(alignment: .leading, spacing: 12) {
                    SearchField(prompt: "Cerca progetto o sezione", text: $search)
                    if let said = ChatCompose.cleaned(search) {
                        found(said)
                    } else {
                        if !session.projects.isEmpty {
                            label("Riapri un progetto")
                            VStack(spacing: 2) {
                                ForEach(session.projects.prefix(3), id: \.path) { row($0) }
                            }
                        }
                        label(others.count == AppSection.here.count ? "Tutte le sezioni" : "Altre sezioni")
                        tiles(others)
                    }
                    GlassDivider()
                    LinkStatusButton(session: session) { router.open(.link) }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 8)
            }
        }
        .lens()
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { router.closePanel() }
    }

    /// Quelle che il Binario adesso non mostra.
    private var others: [AppSection] {
        router.compact && router.project != nil
            ? AppSection.here
            : AppSection.here.filter { !AppSection.tabs.contains($0) }
    }

    @ViewBuilder private func found(_ said: String) -> some View {
        let sections = AppSection.here.filter { $0.title.localizedStandardContains(said) }
        let projects = session.projects.filter { project in
            [project.name, project.description ?? ""].contains { $0.localizedStandardContains(said) }
        }
        if sections.isEmpty && projects.isEmpty { Hint(text: "Niente con queste parole.") }
        if !projects.isEmpty {
            label("Progetti")
            VStack(spacing: 2) { ForEach(projects.prefix(6), id: \.path) { row($0) } }
        }
        if !sections.isEmpty {
            label("Sezioni")
            tiles(sections)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Neon.lilac)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ project: PhoneProjectItem) -> some View {
        Button { router.show(.project(project), in: .projects) } label: {
            HStack(spacing: 12) {
                Cover(art: ProjectCover.art(project))
                    .frame(width: 58, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name).font(.subheadline.weight(.bold))
                    if let kind = ProjectCover.label(project, in: session.gallery) {
                        Text(kind).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func tiles(_ sections: [AppSection]) -> some View {
        // Due per riga, sempre: a quattro, sull'iPad in piedi, i nomi si tagliano.
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
            ForEach(sections) { section in
                Button { router.go(section) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.icon)
                            .font(.body.weight(.medium)).foregroundStyle(Neon.lilac).frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(section.title).font(.subheadline.weight(.semibold))
                            Text(line(section)).font(.caption).foregroundStyle(.secondary)
                                .minimumScaleFactor(0.85)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 50)
                    .tile()
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Com'è adesso, in tre parole.
    private func line(_ section: AppSection) -> String {
        let status = session.status
        switch section {
        case .dashboard: return "Il punto della giornata"
        case .projects: return session.projects.count == 1 ? "Un progetto" : "\(session.projects.count) progetti"
        case .chat: return "Parla col Core"
        case .agents:
            let busy = status?.agents.filter(\.running).count ?? 0
            return busy == 0 ? "Nessuno al lavoro" : "\(busy) al lavoro"
        case .automations: return "Quello che si ripete"
        case .models: return status?.engine?.model ?? "Chi risponde"
        case .apps: return "Dentro questo iPad"
        case .machine: return status?.cpu.map { "Processore al \($0) %" } ?? "Il tuo computer"
        case .voice: return "Parla al computer"
        }
    }
}
#endif
