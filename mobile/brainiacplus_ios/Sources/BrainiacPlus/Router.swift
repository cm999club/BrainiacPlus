// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import Observation
import SwiftUI

/// Le sezioni dell'app, le stesse della barra del computer.
enum AppSection: String, CaseIterable, Identifiable {
    case dashboard, projects, chat, agents, automations, models, apps, machine, voice

    /// Le schede in basso su iPhone; le altre si aprono dalla Plancia.
    static let tabs: [AppSection] = [.dashboard, .projects, .chat, .models, .voice]

    /// Quelle che ci sono su questo dispositivo: le app creative chiedono lo
    /// schermo di un iPad.
    static let here = allCases.filter { $0 != .apps || ThisDevice.name == "iPad" }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: return BoardCopy.title
        case .projects: return "Progetti"
        case .chat: return "Chat"
        case .agents: return "Agenti"
        case .automations: return AutomationCopy.title
        case .models: return "Modelli"
        case .apps: return CraftCopy.title
        case .machine: return "Macchina"
        case .voice: return "Voce"
        }
    }

    var icon: String {
        switch self {
        case .dashboard: return "square.grid.2x2"
        case .projects: return "folder"
        case .chat: return "bubble.left"
        case .agents: return "person.2"
        case .automations: return "calendar.badge.clock"
        case .models: return "cpu"
        case .apps: return "square.stack.3d.up"
        case .machine: return "gauge.with.dots.needle.50percent"
        case .voice: return "mic"
        }
    }
}

/// Le pagine che si aprono da un'altra pagina.
enum Route: Hashable {
    /// Una sezione che su iPhone non ha una scheda sua.
    case section(AppSection)
    case newProject
    case idea(PhoneOutcome, about: String)
    case project(PhoneProjectItem)
    case files(PhoneProjectItem, dir: String)
    case file(PhoneProjectItem, path: String)
    case thread(PhoneProjectItem, id: String, title: String)
    case skills(PhoneProjectItem)
    case identity(PhoneProjectItem)
    case chats(PhoneProjectItem?)
    case chat(OpenedChat)
    case tabletChat(TabletModel)
    case newTabletProject
    case tabletProject(TabletProject)
    case tabletFolder(TabletProject, dir: String)
    case tabletFile(TabletProject, path: String)
    /// La chat di un progetto dell'iPad.
    case tabletWork(TabletProject, TabletModel)
    case newAutomation
    case link
    case licences
}

/// Chi risponde quando si scrive dalla Plancia o dalla Chat.
enum Brain: String {
    case computer, tablet
}

/// Dove si è: la sezione, e le pagine aperte sopra ognuna.
@MainActor
@Observable
final class Router {
    private(set) var section: AppSection
    var paths: [AppSection: [Route]] = [:]
    var brain: Brain {
        didSet { UserDefaults.standard.set(brain.rawValue, forKey: Self.brainKey) }
    }
    /// Le schede in basso al posto della barra: iPhone, o iPad in una
    /// finestra stretta.
    private(set) var compact = false

    private static let brainKey = "brainiacplus.brain"

    /// Il modello locale c'è solo su iPad, e solo se l'app porta il motore
    /// MLX (non nella build di xtool).
    static let hasTabletBrain = ThisDevice.name == "iPad" && TabletEngine.isBuilt

    init(section: AppSection = .dashboard) {
        self.section = section
        let saved = UserDefaults.standard.string(forKey: Self.brainKey).flatMap(Brain.init) ?? .computer
        brain = Self.hasTabletBrain ? saved : .computer
    }

    /// Va a una sezione. Toccare quella in cui si è già torna alla sua prima
    /// pagina, come le schede di Apple.
    func go(_ target: AppSection) {
        if compact && !AppSection.tabs.contains(target) {
            section = .dashboard
            paths[.dashboard] = [.section(target)]
        } else if section == target {
            paths[target] = []
        } else {
            section = target
        }
    }

    /// Apre una pagina sopra quella che si vede.
    func open(_ route: Route) {
        paths[section, default: []].append(route)
    }

    /// Al posto di quella che si vede: un progetto appena creato non torna
    /// alle domande.
    func replace(with routes: [Route]) {
        paths[section] = routes
    }

    func back() {
        guard paths[section]?.isEmpty == false else { return }
        paths[section]?.removeLast()
    }

    /// La finestra ha cambiato misura: una sezione senza scheda diventa una
    /// pagina della Plancia, e viceversa.
    func fit(compact: Bool) {
        guard compact != self.compact else { return }
        self.compact = compact
        if compact, !AppSection.tabs.contains(section) {
            paths[.dashboard] = [.section(section)] + (paths[section] ?? [])
            paths[section] = []
            section = .dashboard
        } else if !compact, section == .dashboard, case .section(let target)? = paths[.dashboard]?.first {
            paths[target] = Array(paths[.dashboard]?.dropFirst() ?? [])
            paths[.dashboard] = []
            section = target
        }
    }

    func path(of section: AppSection) -> Binding<[Route]> {
        Binding(get: { self.paths[section] ?? [] }, set: { self.paths[section] = $0 })
    }

    /// La scheda scelta in basso.
    var tab: Binding<AppSection> {
        Binding(get: { self.section }, set: { self.go($0) })
    }
}
#endif
