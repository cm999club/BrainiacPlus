// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI
import UIKit

/// I progetti del computer, con la copertina di quello che si sta creando.
struct ProjectsView: View {
    let session: SessionClient
    let tablet: TabletChat

    @Environment(Router.self) private var router
    @State private var search = ""
    @State private var place: Brain

    init(session: SessionClient, tablet: TabletChat) {
        self.session = session
        self.tablet = tablet
        _place = State(initialValue: Router.hasTabletBrain && !session.isLinked ? .tablet : .computer)
    }

    private var found: [PhoneProjectItem] {
        guard let said = ChatCompose.cleaned(search) else { return session.projects }
        return session.projects.filter { project in
            [project.name, project.description ?? "", ProjectCover.label(project, in: session.gallery) ?? ""]
                .contains { $0.localizedStandardContains(said) }
        }
    }

    var body: some View {
        Page(
            title: AppSection.projects.title,
            subtitle: place == .tablet ? "Quelli che stanno dentro l'iPad" : count,
            actions: [PageAction(
                title: CreationCopy.title, symbol: "plus", warm: true, disabled: place == .computer && !session.isOpen
            ) {
                router.open(place == .tablet ? .newTabletProject : .newProject)
            }],
            refresh: {
                tablet.projects.reload()
                await session.refresh()
            }
        ) {
            if Router.hasTabletBrain {
                GlassPicker(options: [(Brain.computer, "Computer"), (.tablet, "Questo iPad")], selection: $place)
                    .frame(maxWidth: 280)
            }
        } content: {
            if place == .tablet {
                TabletProjectList(store: tablet.projects)
            } else {
                onComputer
            }
        }
    }

    @ViewBuilder private var onComputer: some View {
        LinkCard(session: session)
        if session.projects.isEmpty {
            if session.isOpen {
                InviteCard(session: session)
                if let gallery = session.gallery { starts(gallery) }
            }
        } else {
            if session.projects.count > 6 {
                SearchField(prompt: "Cerca fra i progetti", text: $search)
            }
            if found.isEmpty { Hint(text: "Nessun progetto con queste parole.") }
            ProjectGrid(projects: found, session: session)
        }
    }

    private var count: String? {
        switch session.projects.count {
        case 0: return nil
        case 1: return "Un progetto sul computer"
        default: return "\(session.projects.count) progetti sul computer"
        }
    }

    /// Senza progetti si comincia da una di queste.
    private func starts(_ gallery: PhoneProjectGallery) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow(text: "Oppure parti da qui")
            OutcomeGrid(outcomes: Array(gallery.shelves.compactMap(\.outcomes.first).prefix(6)), session: session) {
                router.open(.idea($0, about: ""))
            }
        }
    }
}

/// Il campo per cercare, dentro la pagina.
struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Neon.lilac).accessibilityHidden(true)
            TextField(prompt, text: $text)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancella")
            }
        }
        .fieldGlass()
    }
}

/// Le schede dei progetti.
struct ProjectGrid: View {
    let projects: [PhoneProjectItem]
    let session: SessionClient
    /// Quanto è larga almeno una scheda, su uno schermo largo.
    var minimum: CGFloat = 230

    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: width == .compact ? 156 : minimum), spacing: 14, alignment: .top)],
            spacing: 14
        ) {
            ForEach(projects, id: \.path) { ProjectCard(project: $0, session: session) }
        }
    }
}

private struct ProjectCard: View {
    let project: PhoneProjectItem
    let session: SessionClient

    @Environment(Router.self) private var router
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        VStack(spacing: 0) {
            Button { router.open(.project(project)) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    ProjectCoverView(project: project, session: session)
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    ZStack(alignment: .topLeading) {
                        // Su iPhone il nome ha due righe: lo spazio c'è
                        // sempre, così le schede vicine sono alte uguali.
                        if width == .compact {
                            words(name: "A\nA", kind: "A").hidden()
                        }
                        words(
                            name: project.name,
                            kind: ProjectCover.label(project, in: session.gallery) ?? "Progetto")
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 44)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .overlay(alignment: .bottomTrailing) { menu.padding(6) }
        .glass(radius: 20)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func words(name: String, kind: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.headline).lineLimit(width == .compact ? 2 : 1)
            Text(kind).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var menu: some View {
        Menu {
            Button { router.open(.chats(project)) } label: { Label("Chat", systemImage: "bubble.left") }
            Button { router.open(.files(project, dir: "")) } label: {
                Label("I tuoi file", systemImage: "photo.on.rectangle")
            }
            Button { router.open(.identity(project)) } label: { Label("Identità", systemImage: "paintpalette") }
            Button { router.open(.skills(project)) } label: { Label("Skill", systemImage: "wand.and.stars") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.bold))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Altro per \(project.name)")
    }
}

/// La copertina di un progetto, col suo logo in un angolo quando ce l'ha.
struct ProjectCoverView: View {
    let project: PhoneProjectItem
    let session: SessionClient
    /// Il disegno intero, in uno spazio che non ha la sua forma.
    var whole = false

    var body: some View {
        Cover(art: ProjectCover.art(project), whole: whole)
            .overlay(alignment: .topLeading) {
                if let logo = session.logos[project.path] ?? nil, let image = UIImage(data: logo.bytes) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(5)
                        .frame(width: 44, height: 44)
                        .background(Neon.night.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(10)
                        .accessibilityHidden(true)
                }
            }
            .task(id: session.isOpen) { await session.loadLogo(of: project) }
    }
}

// MARK: - La pagina di un progetto

/// Un progetto: da qui si riprende la chat, si guardano i file, si seguono i
/// lavori degli agenti.
struct ProjectView: View {
    let project: PhoneProjectItem
    let session: SessionClient

    @Environment(Router.self) private var router
    @Environment(\.horizontalSizeClass) private var width
    @State private var overview: Live<PhoneProjectOverview>
    @State private var threads: Live<PhoneThreadList>
    @State private var opening = false

    init(project: PhoneProjectItem, session: SessionClient) {
        self.project = project
        self.session = session
        _overview = State(initialValue: Live {
            try await session.read("project.overview", of: project) { SessionResults.overview(from: $0) }
        })
        _threads = State(initialValue: Live {
            try await session.read("threads.list", of: project) { PhoneThreadList.parse($0) }
        })
    }

    var body: some View {
        Page(title: project.name, refresh: { await reload() }) {
            LinkCard(session: session)
            hero
            Columns(from: 760, share: 0.56) {
                jobs
                recent
            } trailing: {
                shelves
                kit
            }
        }
        .task(id: session.isOpen) {
            guard session.isOpen else { return }
            while !Task.isCancelled {
                await reload()
                do { try await Task.sleep(for: SessionClient.refreshEvery) } catch { return }
            }
        }
    }

    private func reload() async {
        await overview.refresh()
        await threads.refresh()
    }

    // MARK: Testata

    private var hero: some View {
        Group {
            if width == .compact {
                VStack(spacing: 0) {
                    ProjectCoverView(project: project, session: session, whole: true).frame(height: 180)
                    words
                }
            } else {
                HStack(spacing: 0) {
                    ProjectCoverView(project: project, session: session, whole: true).frame(width: 320)
                    words
                }
                .frame(minHeight: 220)
            }
        }
        .glass()
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let label = ProjectCover.label(project, in: session.gallery) { Eyebrow(text: label) }
            Text(project.name).font(.title.weight(.heavy)).fixedSize(horizontal: false, vertical: true)
            if let about = overview.value?.description ?? project.description, !about.isEmpty {
                Text(about).font(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            HStack(spacing: 10) {
                Button { newChat() } label: { Label("Chiedi", systemImage: "sparkles") }
                    .buttonStyle(.neon(.warm))
                    .disabled(opening || !session.isOpen)
                Button { router.open(.chats(project)) } label: { Label("Chat", systemImage: "bubble.left") }
                    .buttonStyle(.neon(.quiet))
                if width != .compact {
                    Button { router.open(.files(project, dir: "")) } label: {
                        Label("I tuoi file", systemImage: "photo.on.rectangle")
                    }
                    .buttonStyle(.neon(.quiet))
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func newChat() {
        opening = true
        Task {
            defer { opening = false }
            guard let chat = await session.newChat(in: project.path) else { return }
            router.open(.chat(OpenedChat(ref: chat, title: project.name)))
        }
    }

    // MARK: Lavori

    @ViewBuilder private var jobs: some View {
        GlassSection(title: "Lavori", symbol: "checklist") {
            LiveContent(live: threads) { list in
                if list.threads.isEmpty {
                    Hint(text: "Ancora nessun lavoro. Chiedi qualcosa di grande nella chat del progetto: il Core lo divide e lo affida agli agenti.")
                } else {
                    VStack(spacing: 12) {
                        ForEach(list.threads) { thread in
                            if thread.id != list.threads.first?.id { GlassDivider() }
                            Button { router.open(.thread(project, id: thread.id, title: thread.title)) } label: {
                                ThreadRow(thread: thread)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: File

    @ViewBuilder private var recent: some View {
        GlassSection(title: "File recenti", symbol: "clock") {
            Button("Tutti i file") { router.open(.files(project, dir: "")) }
                .buttonStyle(.plain)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Neon.peach)
        } content: {
            LiveContent(live: overview) { overview in
                if overview.recent.isEmpty {
                    Hint(text: "Ancora nessun file.")
                } else {
                    VStack(spacing: 6) {
                        ForEach(overview.recent, id: \.path) { file in
                            FileRow(
                                name: file.name, type: file.type, isFolder: false, size: file.size,
                                modifiedAt: file.modifiedAt
                            ) { router.open(.file(project, path: file.path)) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var shelves: some View {
        if let folders = overview.value?.folders, !folders.isEmpty {
            GlassSection(title: "Cartelle", symbol: "folder") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 10) {
                    ForEach(folders, id: \.name) { folder in
                        Button { router.open(.files(project, dir: folder.name)) } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Image(systemName: "folder.fill").font(.title2).foregroundStyle(Neon.peach)
                                Text(folder.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(folder.files == 1 ? "1 file" : "\(folder.files) file")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: Il resto

    private var kit: some View {
        GlassSection(title: "Strumenti del progetto", symbol: "wand.and.stars") {
            VStack(spacing: 12) {
                NavigationRow(symbol: "paintpalette", title: "Identità", line: "Nome, colori e caratteri") {
                    router.open(.identity(project))
                }
                GlassDivider()
                NavigationRow(
                    symbol: "wand.and.stars", title: "Skill",
                    line: overview.value.map { $0.skills == 1 ? "1 pronta" : "\($0.skills) pronte" } ?? ""
                ) { router.open(.skills(project)) }
                if let apps = overview.value?.apps, !apps.isEmpty {
                    GlassDivider()
                    HStack(spacing: 12) {
                        SymbolTile(symbol: "square.stack.3d.up")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("App creative").font(.body.weight(.semibold))
                            Text(apps.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
                if let changes = overview.value?.gitChanges, changes > 0 {
                    GlassDivider()
                    HStack(spacing: 12) {
                        SymbolTile(symbol: "pencil.and.list.clipboard", tint: Neon.amber)
                        Text(changes == 1 ? "Una modifica non salvata" : "\(changes) modifiche non salvate")
                            .font(.body.weight(.semibold))
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }
}

/// Una voce che apre un'altra pagina.
struct NavigationRow: View {
    let symbol: String
    let title: String
    var line = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                SymbolTile(symbol: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    if !line.isEmpty { Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Lavori

extension PhoneThreadItem.State {
    var tint: Color {
        switch self {
        case .working: return Neon.periwinkle
        case .blocked: return Neon.amber
        case .reviewReady: return Neon.magenta
        case .done: return Neon.green
        case .failed: return Neon.red
        case .stopped: return .white.opacity(0.7)
        }
    }
}

private struct ThreadRow: View {
    let thread: PhoneThreadItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(thread.title).font(.body.weight(.semibold)).lineLimit(2)
                if let line = thread.summary ?? ChatCompose.cleaned(thread.goal) {
                    Text(line).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            Tag(text: thread.state.word, tint: thread.state.tint)
        }
        .contentShape(Rectangle())
    }
}

/// Un lavoro: cosa deve fare, com'è andato ogni giro, e la persona che
/// scrive, accetta o ferma.
struct ThreadView: View {
    let project: PhoneProjectItem
    let title: String
    let session: SessionClient

    private let id: String
    @State private var live: Live<PhoneThreadItem>
    @State private var draft = ""
    @State private var acting = false
    @State private var confirmingStop = false

    init(project: PhoneProjectItem, id: String, title: String, session: SessionClient) {
        self.project = project
        self.id = id
        self.title = title
        self.session = session
        _live = State(initialValue: Live {
            try await session.read("threads.get", of: project, ["thread": .string(id)]) {
                PhoneThreadItem.parse($0["thread"])
            }
        })
    }

    var body: some View {
        Page(title: title, column: 860, refresh: { await live.refresh() }) {
            LiveContent(live: live) { thread in
                goal(thread)
                if !thread.rounds.isEmpty { rounds(thread) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let thread = live.value, thread.canMessage, session.canAnswer {
                MessageField(
                    placeholder: "Scrivi a questo lavoro…", draft: $draft, sending: acting,
                    canSend: !acting && ChatCompose.cleaned(draft) != nil
                ) { EmptyView() } send: {
                    act("threads.message", ["text": .string(draft)]) { draft = "" }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .readableColumn(900)
                .overNight()
            }
        }
        .confirmationDialog("Fermare questo lavoro?", isPresented: $confirmingStop, titleVisibility: .visible) {
            Button("Ferma", role: .destructive) { act("threads.resolve", ["accepted": .bool(false)]) }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("L'agente si ferma a metà. Quello che ha già fatto resta sul computer.")
        }
        .task(id: session.isOpen) { if session.isOpen { await live.follow() } }
    }

    private func goal(_ thread: PhoneThreadItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Text(thread.title).font(.title2.weight(.heavy)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Tag(text: thread.state.word, tint: thread.state.tint)
            }
            if !thread.goal.isEmpty {
                Text(thread.goal).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let summary = thread.summary, !summary.isEmpty, thread.rounds.isEmpty { Text(summary) }
            if !session.canAnswer && (thread.canAccept || thread.canStop) {
                Hint(text: ComputerCopy.readOnlyThreads)
            } else if thread.canAccept || thread.canStop {
                HStack(spacing: 10) {
                    if thread.canAccept {
                        Button { act("threads.resolve", ["accepted": .bool(true)]) } label: {
                            Label("Accetta", systemImage: "checkmark")
                        }
                        .buttonStyle(.neon(.warm))
                    }
                    if thread.canStop {
                        Button { confirmingStop = true } label: { Label("Ferma", systemImage: "stop.fill") }
                            .buttonStyle(.neon(.danger))
                    }
                }
                .disabled(acting)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private func rounds(_ thread: PhoneThreadItem) -> some View {
        GlassSection(title: "Com'è andata", symbol: "list.bullet") {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(thread.rounds) { round in
                    if round.id != thread.rounds.first?.id { GlassDivider() }
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(round.number)")
                            .font(.subheadline.weight(.bold))
                            .frame(width: 30, height: 30)
                            .background(Neon.violet.opacity(0.5), in: Circle())
                            .accessibilityLabel("Giro \(round.number)")
                        VStack(alignment: .leading, spacing: 4) {
                            if let status = round.status {
                                Text(ComputerCopy.agentStatus(status).capitalizedFirst)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Neon.lilac)
                            }
                            Text(round.summary ?? "Il computer non ricorda più questo giro.")
                                .foregroundStyle(round.summary == nil ? .secondary : .primary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func act(_ method: String, _ params: [String: LinkJSON], then done: @escaping () -> Void = {}) {
        acting = true
        Task {
            defer { acting = false }
            guard let now = await session.thread(method, id, of: project, params) else { return }
            live.set(now)
            done()
        }
    }
}

// MARK: - File

/// Un file o una cartella in elenco.
struct FileRow: View {
    let name: String
    let type: String
    let isFolder: Bool
    let size: Int?
    let modifiedAt: Date?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                SymbolTile(symbol: symbol, tint: isFolder ? Neon.peach : Neon.lilac)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    if !line.isEmpty { Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFolder ? "Cartella \(name)" : name)
    }

    private var symbol: String {
        if isFolder { return "folder.fill" }
        switch type {
        case "image": return "photo"
        case "text": return "doc.text"
        default: return FileKind.symbol(of: name)
        }
    }

    private var line: String {
        [isFolder ? nil : size.map(BoardCopy.fileSize), modifiedAt.map { ChatCopy.since($0, now: Date()) }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

private enum FileKind {
    static func symbol(of name: String) -> String {
        switch (name as NSString).pathExtension.lowercased() {
        case "mp4", "mov", "webm", "mkv": return "film"
        case "mp3", "wav", "ogg", "flac", "m4a": return "waveform"
        case "glb", "gltf", "blend", "stl", "obj": return "cube"
        case "zip", "gz", "tar", "7z": return "doc.zipper"
        case "pdf": return "doc.richtext"
        default: return "doc"
        }
    }
}

/// Una cartella del progetto, in sola lettura.
struct FilesView: View {
    let project: PhoneProjectItem
    let dir: String
    let session: SessionClient

    @Environment(Router.self) private var router
    @State private var live: Live<PhoneFolderListing>

    init(project: PhoneProjectItem, dir: String, session: SessionClient) {
        self.project = project
        self.dir = dir
        self.session = session
        _live = State(initialValue: Live {
            try await session.read("project.files", of: project, ["dir": .string(dir)]) {
                PhoneFolderListing.parse($0)
            }
        })
    }

    var body: some View {
        Page(
            title: dir.isEmpty ? "I tuoi file" : (dir as NSString).lastPathComponent,
            subtitle: dir.isEmpty ? project.name : "\(project.name) · \(dir)",
            column: 860,
            refresh: { await live.refresh() }
        ) {
            LinkCard(session: session)
            LiveContent(live: live) { listing in
                if listing.entries.isEmpty {
                    Hint(text: "Questa cartella è vuota.")
                } else {
                    VStack(spacing: 6) {
                        ForEach(listing.entries) { entry in
                            FileRow(
                                name: entry.name, type: entry.type, isFolder: entry.isFolder, size: entry.size,
                                modifiedAt: entry.modifiedAt
                            ) {
                                router.open(entry.isFolder
                                    ? .files(project, dir: entry.path) : .file(project, path: entry.path))
                            }
                        }
                    }
                    .padding(14)
                    .glass()
                    if listing.truncated { Hint(text: "Ce ne sono altri: qui si vedono i primi.") }
                }
            }
        }
        .task(id: session.isOpen) { if session.isOpen { await live.refresh() } }
    }
}

/// L'anteprima di un file: l'immagine o il testo che il computer manda.
struct FileView: View {
    let project: PhoneProjectItem
    let path: String
    let session: SessionClient

    @State private var live: Live<PhoneFilePreview>

    init(project: PhoneProjectItem, path: String, session: SessionClient) {
        self.project = project
        self.path = path
        self.session = session
        _live = State(initialValue: Live {
            try await session.read("project.file", of: project, ["path": .string(path)]) {
                PhoneFilePreview.parse($0)
            }
        })
    }

    var body: some View {
        Page(
            title: (path as NSString).lastPathComponent,
            subtitle: live.value?.size.map { "\(path) · \(BoardCopy.fileSize($0))" } ?? path,
            column: 860,
            refresh: { await live.refresh() }
        ) {
            LiveContent(live: live) { preview in
                switch preview.content {
                case .image(let data):
                    if let image = UIImage(data: data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel(preview.name)
                    } else {
                        Hint(text: "Il computer ha mandato un'immagine che qui non si apre.")
                    }
                case .text(let text, let truncated):
                    Text(text)
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .glass()
                    if truncated { Hint(text: "Il file continua: per leggerlo tutto aprilo sul computer.") }
                case .none(let reason):
                    Hint(text: reason)
                }
            }
        }
        .task(id: session.isOpen) { if session.isOpen { await live.refresh() } }
    }
}

// MARK: - Skill e identità

/// Le skill del progetto. «Usa» apre una chat col testo già nel campo: lo
/// manda la persona.
struct SkillsView: View {
    let project: PhoneProjectItem
    let session: SessionClient

    @Environment(Router.self) private var router
    @State private var live: Live<[PhoneSkillItem]>
    @State private var using: String?
    @State private var failure: String?

    init(project: PhoneProjectItem, session: SessionClient) {
        self.project = project
        self.session = session
        _live = State(initialValue: Live {
            try await session.read("skills.list", of: project) { SessionResults.skills(from: $0) }
        })
    }

    var body: some View {
        Page(title: "Skill", subtitle: project.name, column: 860, refresh: { await live.refresh() }) {
            if let failure { Warning(text: failure) }
            LiveContent(live: live) { skills in
                if skills.isEmpty {
                    Hint(text: "Questo progetto non ha ancora skill: si scrivono sul computer, dal pannello del progetto.")
                }
                ForEach(skills, id: \.name) { skill in
                    HStack(spacing: 12) {
                        SymbolTile(symbol: "wand.and.stars", tint: Neon.peach)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(skill.name).font(.headline)
                            if !skill.description.isEmpty {
                                Text(skill.description).font(.subheadline).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 8)
                        Button("Usa") { use(skill) }
                            .buttonStyle(.neon(.violet, .small))
                            .disabled(using != nil)
                    }
                    .padding(14)
                    .glass(radius: 20)
                }
            }
        }
        .task(id: session.isOpen) { if session.isOpen { await live.refresh() } }
    }

    private func use(_ skill: PhoneSkillItem) {
        using = skill.name
        failure = nil
        Task {
            defer { using = nil }
            do {
                let body = try await session.read("skills.get", of: project, ["name": .string(skill.name)]) {
                    SessionResults.skillBody(from: $0)
                }
                guard let chat = await session.newChat(in: project.path) else { return }
                router.open(.chat(OpenedChat(ref: chat, title: skill.name, draft: body.content)))
            } catch let error as ReadFailure {
                failure = error.reason
            } catch {
                failure = LinkCopy.lostLink
            }
        }
    }
}

/// L'identità del progetto: nome, colori e caratteri, in sola lettura.
struct IdentityView: View {
    let project: PhoneProjectItem
    let session: SessionClient

    /// Il valore di dentro è nil se il progetto non ha ancora un'identità.
    @State private var live: Live<PhoneIdentityItem?>

    init(project: PhoneProjectItem, session: SessionClient) {
        self.project = project
        self.session = session
        _live = State(initialValue: Live {
            try await session.read("project.identity", of: project) { answer -> PhoneIdentityItem?? in
                .some(SessionResults.identity(from: answer))
            }
        })
    }

    var body: some View {
        Page(title: "Identità", subtitle: project.name, column: 860, refresh: { await live.refresh() }) {
            LiveContent(live: live) { identity in
                if let identity {
                    name(identity)
                    colours(identity)
                    fonts(identity)
                } else {
                    Hint(text: "Questo progetto non ha ancora un'identità. Si sceglie sul computer, nel pannello «Brand e identità».")
                }
            }
        }
        .task(id: session.isOpen) { if session.isOpen { await live.refresh() } }
    }

    private func name(_ identity: PhoneIdentityItem) -> some View {
        HStack(spacing: 16) {
            if let logo = session.logos[project.path] ?? nil, let image = UIImage(data: logo.bytes) {
                Image(uiImage: image).resizable().scaledToFit().frame(width: 72, height: 72)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(identity.name).font(.largeTitle.weight(.heavy))
                if !identity.tagline.isEmpty { Text(identity.tagline).font(.title3).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .glass()
    }

    private func colours(_ identity: PhoneIdentityItem) -> some View {
        let main: [(String, String?)] = [
            ("Primario", identity.primary), ("Secondario", identity.secondary), ("Accento", identity.accent),
            ("Sfondo chiaro", identity.background?.light), ("Sfondo scuro", identity.background?.dark),
            ("Testo chiaro", identity.text?.light), ("Testo scuro", identity.text?.dark),
        ]
        let known = main.compactMap { label, hex in hex.map { (label: label, hex: $0) } }
        return GlassSection(title: "Colori", symbol: "paintpalette") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12)], spacing: 12) {
                ForEach(known, id: \.label) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color(hexText: item.hex) ?? .gray)
                            .frame(height: 64)
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(.white.opacity(0.2), lineWidth: 1)
                            }
                        Text(item.label).font(.subheadline.weight(.semibold))
                        Text(item.hex).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
        }
    }

    @ViewBuilder private func fonts(_ identity: PhoneIdentityItem) -> some View {
        let known = [("Titoli", identity.fontDisplay), ("Testo", identity.fontBody), ("Codice", identity.fontMono)]
            .compactMap { label, font in font.map { (label: label, font: $0) } }
        if !known.isEmpty {
            GlassSection(title: "Caratteri", symbol: "textformat") {
                VStack(spacing: 10) {
                    ForEach(known, id: \.label) { item in
                        HStack {
                            Text(item.label).foregroundStyle(.secondary)
                            Spacer()
                            Text(item.font).fontWeight(.semibold)
                        }
                    }
                }
            }
        }
    }
}
#endif
