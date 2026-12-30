// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

// La barra dell'app, la stessa del computer (`lib/core/widgets/bar/`): il
// Binario dice dove si va e porta il Core, l'Isola in cima a ogni pagina dice
// dove si è (`BarIsland.swift`). Su iPhone il Binario sta sotto il pollice,
// su iPad è la colonna a sinistra.

// MARK: - Il vetro della barra

/// Il vetro spesso dei pezzi della barra, dipinto: una notte sua che ferma
/// quello che le scorre dietro, la luce che gira dentro il bordo.
private struct LensGlass: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .environment(\.onGlass, true)
            .background {
                ZStack {
                    shape.fill(Neon.night.opacity(0.92))
                    shape.fill(LinearGradient(
                        colors: [
                            Color(hex: 0x7A5BD0).opacity(0.42), Neon.nebula.opacity(0.5),
                            Color(hex: 0x5A34B8).opacity(0.4),
                        ],
                        startPoint: .top, endPoint: .bottom))
                    shape.strokeBorder(.white.opacity(0.24), lineWidth: 6).blur(radius: 3)
                }
                .clipShape(shape)
                .shadow(color: .black.opacity(0.4), radius: 10, y: 5)
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.8), .white.opacity(0.3), Neon.lilac.opacity(0.65)],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 1.4)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    /// Un pezzo della barra.
    func lens(radius: CGFloat = 18) -> some View { modifier(LensGlass(radius: radius)) }
}

// MARK: - Il Binario

/// Dove si va: Plancia, Progetti, il Core, Chat, Agenti. Su iPhone, dentro un
/// progetto, sono le stanze di quel progetto; le otto sezioni restano
/// nell'Isola.
struct Binario: View {
    let axis: Axis
    let session: SessionClient
    @Bindable var router: Router

    /// Tutto lo spazio che prende la colonna su iPad, margine compreso.
    static let width: CGFloat = 92
    /// Lo spazio che le pagine le lasciano in fondo su iPhone.
    static let room: CGFloat = 70

    private static let ball: CGFloat = 66

    var body: some View {
        Group {
            if axis == .horizontal { across } else { down }
        }
        // Come nelle schede di Apple: la scritta non cresce, chi la vuole
        // grande tiene premuto.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Binario")
    }

    private var across: some View {
        let items = compactItems
        return HStack(spacing: 2) {
            ForEach(items.prefix(2)) { slot($0) }
            Color.clear.frame(width: Self.ball + 6)
            ForEach(items.dropFirst(2)) { slot($0) }
        }
        .padding(5)
        .frame(height: 62)
        .lens(radius: 20)
        .overlay { core.offset(y: -11) }
        .padding(.horizontal, 10)
    }

    private var down: some View {
        let items = sections
        return VStack(spacing: 4) {
            ForEach(items.prefix(2)) { slot($0) }
            core.padding(.vertical, 6)
            ForEach(items.dropFirst(2)) { slot($0) }
            Spacer(minLength: 8)
            if Router.hasTabletBrain && !router.answersHere { brains }
        }
        .padding(6)
        .frame(width: 76)
        .frame(maxHeight: .infinity)
        .lens(radius: 22)
        .padding(.leading, 10)
        .padding(.vertical, 8)
        .frame(width: Self.width, alignment: .leading)
    }

    // MARK: Le voci

    private struct Item: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let selected: Bool
        var badge = 0
        let run: () -> Void
    }

    private var compactItems: [Item] {
        guard let project = router.project else { return sections }
        return ProjectPlace.allCases.map { place in
            Item(id: place.rawValue, title: place.title, symbol: place.icon, selected: router.place == place) {
                router.go(place, of: project)
            }
        }
    }

    private var sections: [Item] {
        AppSection.tabs.map { section in
            Item(
                id: section.id, title: section.title, symbol: section.icon,
                selected: router.section == section && !router.isElsewhere,
                badge: section == .agents ? session.interactions.count : 0
            ) { router.go(section) }
        }
    }

    private func slot(_ item: Item) -> some View {
        Button(action: item.run) {
            VStack(spacing: 4) {
                Image(systemName: item.symbol)
                    .symbolVariant(item.selected ? .fill : .none)
                    .font(.system(size: 19, weight: .medium))
                    .frame(height: 23)
                    .overlay(alignment: .topTrailing) {
                        if item.badge > 0 { Badge(count: item.badge).offset(x: 13, y: -7) }
                    }
                Text(item.title)
                    .font(.caption2.weight(item.selected ? .bold : .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(item.selected ? .white : .white.opacity(0.82))
            .frame(maxWidth: .infinity, minHeight: 52)
            .background { if item.selected { Here() } }
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.badge > 0 ? "\(item.title), \(item.badge) in attesa" : item.title)
        .accessibilityAddTraits(item.selected ? .isSelected : [])
        .accessibilityIdentifier("rail.\(item.id)")
        .accessibilityShowsLargeContentViewer { Label(item.title, systemImage: item.symbol) }
    }

    // MARK: Il Core

    private var core: some View {
        CoreBall(size: Self.ball, busy: session.status?.busy == true, waiting: session.interactions.count) {
            router.toggleCore()
        }
        .accessibilityAddTraits(router.panel == .core ? .isSelected : [])
        .accessibilityIdentifier("rail.core")
    }

    // MARK: Chi risponde

    private var brains: some View {
        VStack(spacing: 4) {
            Text("Chi risponde")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Neon.lilac)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            slot(Item(
                id: "computer", title: "Computer", symbol: "desktopcomputer", selected: router.brain == .computer
            ) { router.brain = .computer })
            slot(Item(
                id: "tablet", title: "Questo iPad", symbol: "ipad", selected: router.brain == .tablet
            ) { router.brain = .tablet })
        }
    }
}

/// «Sei qui»: il vetro acceso sotto una voce del Binario.
private struct Here: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        shape
            .fill(Neon.cool)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.25)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1.2)
            }
            .shadow(color: Neon.violet.opacity(0.55), radius: 7)
    }
}

/// Quante cose aspettano la persona.
private struct Badge: View {
    let count: Int

    var body: some View {
        Text("\(count)")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .frame(minWidth: 18, minHeight: 18)
            .background(Neon.coral, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Il Core: il marchio, una volta sola in tutta l'app. Un tocco apre il
/// pannello per chiedere e per creare.
private struct CoreBall: View {
    let size: CGFloat
    let busy: Bool
    let waiting: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(RadialGradient(
                    colors: [Neon.nebula, Neon.night], center: .center, startRadius: 0, endRadius: size / 2))
                if let mark = Art.image("brand-mark") {
                    Image(uiImage: mark).resizable().scaledToFit().frame(width: size * 0.66)
                }
                Circle().strokeBorder(
                    LinearGradient(colors: [Neon.peach, Neon.orange, Neon.coral], startPoint: .top, endPoint: .bottom),
                    lineWidth: 3)
                Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1)
            }
            .frame(width: size, height: size)
            .shadow(color: Neon.orange.opacity(busy ? 0.85 : 0.5), radius: busy ? 13 : 8)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(waiting > 0 ? "Core, \(BoardCopy.said(nil, waiting: waiting))" : "Core")
        .accessibilityHint("Chiedi qualcosa o crea un progetto")
        .accessibilityShowsLargeContentViewer { Label("Core", systemImage: "sparkles") }
    }
}

// MARK: - Il pannello del Core

/// Quello che si apre toccando il Core: cosa dice «lei», il campo per
/// chiedere, cosa si può creare e i lavori in corso.
struct CoreSheet: View {
    let session: SessionClient
    let tablet: TabletChat

    @Environment(Router.self) private var router
    @State private var opening = false

    var body: some View {
        FittingScroll {
            VStack(alignment: .leading, spacing: 14) {
                says
                AskField(session: session, tablet: tablet, placeholder: "Cosa vuoi fare?")
                label("Crea")
                HStack(spacing: 8) {
                    make("Progetto", "plus") { router.show(.newProject, in: .projects) }
                    make("Chat", "bubble.left") { newChat() }
                    make("Attività", "calendar.badge.plus") { router.show(.newAutomation, in: .automations) }
                }
                if let agents = session.status?.agents, !agents.isEmpty {
                    label("Lavori in corso")
                    VStack(spacing: 10) {
                        ForEach(agents.prefix(3), id: \.id) { agent in
                            if agent.id != agents.first?.id { GlassDivider() }
                            job(agent)
                        }
                    }
                }
            }
            .padding(14)
        }
        .scrollDismissesKeyboard(.interactively)
        .lens(radius: 22)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Core")
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { router.closePanel() }
    }

    private var says: some View {
        let waiting = session.interactions.count
        return HStack(spacing: 4) {
            Lei(pose: session.status?.busy == true ? .thinking : .hello, height: 132)
                .frame(width: 84)
            VStack(alignment: .leading, spacing: 8) {
                Text(BoardCopy.said(session.status, waiting: waiting))
                    .font(waiting > 0 ? .subheadline : .headline)
                    .foregroundStyle(waiting > 0 ? Color.white.opacity(0.75) : .white)
                if let first = session.interactions.first {
                    Text(first.title).font(.headline).lineLimit(3)
                    Button { router.go(.agents) } label: { Label("Rispondi", systemImage: "arrow.right") }
                        .buttonStyle(.neon(.warm, .small))
                } else if let line = session.status.map(ComputerCopy.core) {
                    Text(line).font(.subheadline).foregroundStyle(.secondary)
                } else if !session.isLinked {
                    Button { router.open(.link) } label: { Label(BoardCopy.linkTitle, systemImage: "qrcode.viewfinder") }
                        .buttonStyle(.neon(.warm, .small))
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Neon.night.opacity(0.6), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(Neon.orange.opacity(0.6), lineWidth: 1)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Neon.lilac)
            .accessibilityAddTraits(.isHeader)
    }

    private func make(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(Neon.peach)
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .tile()
        }
        .buttonStyle(.plain)
        .opacity(session.isOpen && !opening ? 1 : 0.45)
        .disabled(!session.isOpen || opening)
    }

    private func job(_ agent: PhoneAgentItem) -> some View {
        Button { router.go(.agents) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(agent.prompt.isEmpty ? "Un compito" : agent.prompt)
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                    if let name = ComputerCopy.projectName(agent.project) {
                        Text(name).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Tag(
                    text: ComputerCopy.agentStatus(agent.status).capitalizedFirst,
                    tint: agent.running ? Neon.peach : Neon.lilac)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func newChat() {
        opening = true
        Task {
            defer { opening = false }
            let project = router.project
            guard let chat = await session.newChat(in: project?.path) else { return }
            router.showChat(OpenedChat(ref: chat, title: project?.name ?? ChatCopy.newChat))
        }
    }
}

extension View {
    /// Una casella dentro un pannello della barra.
    func tile() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return background(.white.opacity(0.08), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.14), lineWidth: 1) }
            .contentShape(shape)
    }
}

/// Alto quanto il suo contenuto, e quando non ci sta scorre. Il contenuto è
/// sempre lo stesso: con `ViewThatFits` un campo perderebbe la tastiera appena
/// lei si apre.
struct FittingScroll<Content: View>: View {
    @ViewBuilder let content: Content

    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            content.background {
                GeometryReader { proxy in
                    Color.clear.onChange(of: proxy.size.height, initial: true) { height = proxy.size.height }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: height)
    }
}
#endif
