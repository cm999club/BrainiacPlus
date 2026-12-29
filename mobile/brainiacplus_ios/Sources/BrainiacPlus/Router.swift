// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import Observation
import SwiftUI

/// Le sezioni dell'app, le stesse della barra del computer.
enum AppSection: String, CaseIterable, Identifiable {
    case dashboard, projects, chat, agents, automations, models, apps, machine, voice

    /// Le voci del Binario; le altre si aprono dall'Isola.
    static let tabs: [AppSection] = [.dashboard, .projects, .chat, .agents]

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
    case brand(PhoneProjectItem)
    case brandPicture(PhoneProjectItem, PhoneBrandFile)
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

/// Le stanze di un progetto: su iPhone il Binario porta qui.
enum ProjectPlace: String, CaseIterable {
    case threads, files, brand, skills

    var title: String {
        switch self {
        case .threads: return "Thread"
        case .files: return "File"
        case .brand: return "Brand"
        case .skills: return "Skill"
        }
    }

    var icon: String {
        switch self {
        case .threads: return "checklist"
        case .files: return "folder"
        case .brand: return "paintpalette"
        case .skills: return "wand.and.stars"
        }
    }
}

/// Quello che la barra ha aperto sopra la pagina.
enum BarPanel: Equatable {
    case island(IsolaHead)
    case core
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
    /// Il Binario sotto il pollice invece che a sinistra: iPhone, o iPad in
    /// una finestra stretta.
    private(set) var compact = false
    private(set) var panel: BarPanel?

    /// Nelle pagine dei progetti dell'iPad e nella chat col suo modello chi
    /// risponde è già deciso: lo scambio nel Binario direbbe altro.
    var answersHere: Bool {
        switch paths[section]?.last {
        case .tabletChat, .tabletProject, .tabletFolder, .tabletFile, .tabletWork: return true
        default: return false
        }
    }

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
        panel = nil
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
        panel = nil
        paths[section, default: []].append(route)
    }

    /// Al posto di quella che si vede: un progetto appena creato non torna
    /// alle domande.
    func replace(with routes: [Route]) {
        panel = nil
        paths[section] = routes
    }

    func back() {
        panel = nil
        guard paths[section]?.isEmpty == false else { return }
        paths[section]?.removeLast()
    }

    /// Apre una pagina di un'altra sezione, dalla barra.
    func show(_ route: Route, in target: AppSection) {
        go(target)
        if compact && !AppSection.tabs.contains(target) {
            paths[.dashboard]?.append(route)
        } else {
            paths[target] = [route]
        }
    }

    /// La chat appena nata dal Core: dentro un progetto resta lì, se no è
    /// nella sezione Chat.
    func showChat(_ chat: OpenedChat) {
        if project != nil { open(.chat(chat)) } else { show(.chat(chat), in: .chat) }
    }

    // MARK: Il progetto in cui si è

    /// Il progetto aperto nella sezione che si vede.
    var project: PhoneProjectItem? {
        for case .project(let project) in (paths[section] ?? []).reversed() { return project }
        return nil
    }

    /// La sua stanza che si vede; nil in una chat.
    var place: ProjectPlace? {
        guard project != nil else { return nil }
        switch paths[section]?.last {
        case .project?, .thread?: return .threads
        case .files?, .file?: return .files
        case .brand?, .brandPicture?: return .brand
        case .skills?: return .skills
        default: return nil
        }
    }

    /// Passa a un'altra stanza dello stesso progetto: indietro si torna al
    /// progetto.
    func go(_ place: ProjectPlace, of project: PhoneProjectItem) {
        panel = nil
        var path = paths[section] ?? []
        guard let home = path.lastIndex(of: .project(project)) else { return }
        path.removeSubrange((home + 1)...)
        switch place {
        case .threads: break
        case .files: path.append(.files(project, dir: ""))
        case .brand: path.append(.brand(project))
        case .skills: path.append(.skills(project))
        }
        paths[section] = path
    }

    /// Su iPhone Automazioni, Modelli, Macchina e Voce sono pagine sopra la
    /// Plancia: nel Binario nessuna voce è «sei qui».
    var isElsewhere: Bool {
        if case .section? = paths[section]?.first { return true }
        return false
    }

    // MARK: I pannelli della barra

    func toggleIsland(_ head: IsolaHead) {
        if case .island? = panel { panel = nil } else { panel = .island(head) }
    }

    func toggleCore() { panel = panel == .core ? nil : .core }

    func closePanel() { panel = nil }

    /// La finestra ha cambiato misura: una sezione senza scheda diventa una
    /// pagina della Plancia, e viceversa.
    func fit(compact: Bool) {
        guard compact != self.compact else { return }
        panel = nil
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

    /// La sezione che si vede, per la pila di iPhone.
    var tab: Binding<AppSection> {
        Binding(get: { self.section }, set: { self.go($0) })
    }
}
#endif
