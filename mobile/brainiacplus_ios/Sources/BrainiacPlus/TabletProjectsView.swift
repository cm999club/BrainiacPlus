// NON VERIFICATO su un iPad vero: compila solo con l'SDK iOS.
#if canImport(UIKit)
import BrainiacLink
import Observation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// I progetti che stanno dentro l'iPad, nella cartella «Progetti» che si
/// vede anche dall'app File.
@MainActor
@Observable
final class TabletProjectStore {
    private(set) var all: [TabletProject] = []

    @ObservationIgnored let folder = TabletProjects(
        home: URL.documentsDirectory.appending(path: "Progetti", directoryHint: .isDirectory))

    func reload() { all = folder.all() }

    #if DEBUG
    /// Un progetto vero nel Simulatore, per le foto della CI.
    func showDemo() -> TabletProject? {
        guard let trip = try? create("Viaggio a Lisbona", about: "Tre giorni a giugno, a piedi e in tram.") else {
            return folder.all().first
        }
        try? trip.space.write("appunti/primo-giorno.md", "Alfama la mattina, tram 28 nel pomeriggio.")
        try? trip.space.write("programma.md", "# Tre giorni\n\n1. Alfama\n2. Belém\n3. Sintra\n")
        try? trip.space.write("programma.md", "# Tre giorni\n\n1. Alfama e il tram 28\n2. Belém\n3. Sintra\n")
        reload()
        return trip
    }
    #endif

    func create(_ name: String, about: String) throws -> TabletProject {
        defer { reload() }
        return try folder.create(name, about: about)
    }

    func rename(_ project: TabletProject, to name: String) throws -> TabletProject {
        defer { reload() }
        return try folder.rename(project, to: name)
    }

    func delete(_ project: TabletProject) throws {
        defer { reload() }
        try folder.delete(project)
    }
}

// MARK: - L'elenco

/// I progetti dell'iPad, nella sezione «Progetti».
struct TabletProjectList: View {
    let store: TabletProjectStore

    @Environment(Router.self) private var router

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Hint(text: TabletCopy.projects)
            if store.all.isEmpty {
                HStack(spacing: 20) {
                    Lei(pose: .talking, height: 240)
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Qui non c'è ancora niente.").font(.title3.bold())
                        Button { router.open(.newTabletProject) } label: { Label("Crea il primo", systemImage: "plus") }
                            .buttonStyle(.neon(.warm))
                    }
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 14, alignment: .top)], spacing: 14) {
                ForEach(store.all) { project in
                    Button { router.open(.tabletProject(project)) } label: {
                        HStack(spacing: 14) {
                            SymbolTile(symbol: "folder.fill", tint: Neon.peach, size: 48)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(project.name).font(.headline).lineLimit(2)
                                Text(ChatCopy.since(project.changedAt, now: Date()))
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(16)
                        .glass(radius: 20)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear { store.reload() }
    }
}

/// Un progetto nuovo dentro l'iPad: il nome, e l'idea se c'è.
struct NewTabletProjectView: View {
    let store: TabletProjectStore

    @Environment(Router.self) private var router
    @State private var name = ""
    @State private var about = ""
    @State private var failure: String?

    var body: some View {
        Page(title: "Nuovo progetto sull'iPad", column: 640) {
            Hint(text: TabletCopy.projects)
            GlassSection(title: "Come si chiama?", symbol: "folder.badge.plus") {
                TextField("Il nome", text: $name).fieldGlass().submitLabel(.done)
                TextField("Di cosa parla? Puoi anche lasciarlo vuoto.", text: $about, axis: .vertical)
                    .lineLimit(3...8)
                    .fieldGlass()
                if let failure { Warning(text: failure) }
                Button(action: create) { Label("Crea", systemImage: "sparkles") }
                    .buttonStyle(.neon(.warm))
                    .disabled(TabletProjects.cleaned(name) == nil)
            }
        }
    }

    private func create() {
        do {
            router.replace(with: [.tabletProject(try store.create(name, about: about))])
        } catch {
            failure = error.localizedDescription
        }
    }
}

// MARK: - Un progetto

struct TabletProjectView: View {
    let project: TabletProject
    let chat: TabletChat

    @Environment(Router.self) private var router
    @State private var question = ""
    @State private var renaming = false
    @State private var name = ""
    @State private var deleting = false
    @State private var failure: String?

    var body: some View {
        Page(
            title: project.name,
            actions: [
                PageAction(title: "Cambia nome", symbol: "pencil") {
                    name = project.name
                    renaming = true
                },
                PageAction(title: "Elimina", symbol: "trash") { deleting = true },
            ]
        ) {
            if let failure { Warning(text: failure) }
            Columns(from: 760, share: 0.5) {
                ask
            } trailing: {
                TabletFiles(project: project, dir: "")
            }
        }
        .alert("Cambia nome", isPresented: $renaming) {
            TextField("Il nome", text: $name)
            Button("Salva", action: rename)
            Button("Annulla", role: .cancel) {}
        }
        .alert("Eliminare «\(project.name)»?", isPresented: $deleting) {
            Button("Elimina", role: .destructive, action: delete)
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Si eliminano anche i suoi file, e non si possono riavere.")
        }
    }

    @ViewBuilder private var ask: some View {
        GlassSection(title: "Chiedi", symbol: "sparkles") {
            if let model = chat.store.firstReady {
                Hint(text: "Il modello dell'iPad legge e scrive i file di questo progetto, e di nessun altro posto.")
                MessageField(
                    placeholder: "Per esempio: riordina gli appunti", draft: $question, sending: false,
                    canSend: ChatCompose.cleaned(question) != nil
                ) {
                    EmptyView()
                } send: {
                    chat.ask(question, model, in: project)
                    question = ""
                    router.open(.tabletWork(project, model))
                }
                Button { router.open(.tabletWork(project, model)) } label: {
                    Label("Apri la chat", systemImage: "bubble.left")
                }
                .buttonStyle(.neon(.quiet))
            } else {
                Hint(text: "Per lavorare qui serve un modello dentro l'iPad. I file li puoi scrivere anche a mano.")
                Button { router.go(.models) } label: { Label("Scarica un modello", systemImage: "arrow.down.circle") }
                    .buttonStyle(.neon(.warm))
            }
        }
    }

    private func rename() {
        do {
            router.replace(with: [.tabletProject(try chat.projects.rename(project, to: name))])
        } catch {
            failure = error.localizedDescription
        }
    }

    private func delete() {
        do {
            try chat.projects.delete(project)
            router.back()
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// Una cartella dentro un progetto dell'iPad.
struct TabletFolderView: View {
    let project: TabletProject
    let dir: String

    var body: some View {
        Page(title: (dir as NSString).lastPathComponent, subtitle: "\(project.name) · \(dir)", column: 860) {
            TabletFiles(project: project, dir: dir)
        }
    }
}

/// I file di una cartella, con quello che si può aggiungere.
private struct TabletFiles: View {
    let project: TabletProject
    let dir: String

    @Environment(Router.self) private var router
    @State private var items: [TabletWorkspace.Item] = []
    @State private var bringing = false
    @State private var writing = false
    @State private var name = ""
    @State private var failure: String?

    var body: some View {
        GlassSection(title: dir.isEmpty ? "I tuoi file" : "Cosa c'è dentro", symbol: "doc.on.doc") {
            HStack(spacing: 8) {
                Button("Testo") {
                    name = ""
                    writing = true
                }
                .buttonStyle(.neon(.quiet, .small))
                .accessibilityLabel("Nuovo testo")
                if dir.isEmpty {
                    Button("Aggiungi") { bringing = true }.buttonStyle(.neon(.violet, .small))
                }
            }
        } content: {
            if let failure { Warning(text: failure) }
            if items.isEmpty { Hint(text: "Ancora nessun file.") }
            VStack(spacing: 6) {
                ForEach(items, id: \.path) { item in
                    FileRow(
                        name: (item.path as NSString).lastPathComponent, type: "", isFolder: item.isFolder,
                        size: item.bytes, modifiedAt: nil
                    ) {
                        router.open(item.isFolder
                            ? .tabletFolder(project, dir: item.path) : .tabletFile(project, path: item.path))
                    }
                }
            }
        }
        .onAppear(perform: reload)
        .fileImporter(isPresented: $bringing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            attempt {
                for url in try result.get() {
                    // Un file di un'altra app si legge solo dentro questo permesso.
                    let allowed = url.startAccessingSecurityScopedResource()
                    defer { if allowed { url.stopAccessingSecurityScopedResource() } }
                    _ = try project.space.bring(url)
                }
            }
        }
        .alert("Nuovo testo", isPresented: $writing) {
            TextField("Il nome del file", text: $name)
            Button("Crea", action: create)
            Button("Annulla", role: .cancel) {}
        }
    }

    private func create() {
        attempt {
            guard let clean = TabletProjects.cleaned(name) else { throw TabletProjects.Failure.unnamed }
            let file = (clean as NSString).pathExtension.isEmpty ? "\(clean).md" : clean
            let path = dir.isEmpty ? file : "\(dir)/\(file)"
            if (try? project.space.file(path)) == nil { try project.space.write(path, "") }
            router.open(.tabletFile(project, path: path))
        }
    }

    private func reload() {
        do { items = try project.space.list(dir) } catch { failure = error.localizedDescription }
    }

    private func attempt(_ work: () throws -> Void) {
        failure = nil
        do { try work() } catch { failure = error.localizedDescription }
        reload()
    }
}

/// Un file dell'iPad: il testo si cambia qui, un'immagine si guarda.
struct TabletFileView: View {
    let project: TabletProject
    let path: String

    @State private var text = ""
    @State private var saved: String?
    @State private var image: UIImage?
    @State private var hasBefore = false
    @State private var failure: String?

    var body: some View {
        Page(title: (path as NSString).lastPathComponent, subtitle: "\(project.name) · \(path)", column: 860) {
            HStack(spacing: 10) {
                if saved != nil {
                    Button { save() } label: { Label("Salva", systemImage: "checkmark") }
                        .buttonStyle(.neon(.warm))
                        .disabled(text == saved)
                    if hasBefore {
                        Button { putBack() } label: { Label("Com'era prima", systemImage: "arrow.uturn.backward") }
                            .buttonStyle(.neon(.quiet))
                    }
                }
                if let url = try? project.space.file(path) {
                    ShareLink(item: url) { Label("Condividi", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.neon(.quiet))
                }
            }
            if let failure { Warning(text: failure) }
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(path)
            } else if saved != nil {
                TextEditor(text: $text)
                    .font(.body.monospaced())
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 420)
                    .padding(14)
                    .glass()
            }
        }
        .onAppear(perform: load)
        // Uscire non butta quello che si è scritto.
        .onDisappear { if let saved, saved != text { save() } }
    }

    private func load() {
        guard saved == nil, image == nil else { return }
        do {
            let url = try project.space.file(path)
            if UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
                image = UIImage(contentsOfFile: url.path)
                if image == nil { failure = "Questa immagine non si apre." }
            } else {
                text = try project.space.contents(path)
                saved = text
                hasBefore = project.space.before(path)
            }
        } catch {
            failure = error.localizedDescription
        }
    }

    private func save() {
        do {
            try project.space.write(path, text)
            saved = text
            hasBefore = project.space.before(path)
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }

    private func putBack() {
        do {
            if text != saved { try project.space.write(path, text) }
            try project.space.putBack(path)
            text = try project.space.contents(path)
            saved = text
        } catch {
            failure = error.localizedDescription
        }
    }
}

/// I comandi eseguiti dal modello prima di una risposta.
struct TabletSteps: View {
    let steps: [TabletStep]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(steps) { step in
                Label {
                    Text(step.label).font(.subheadline).lineLimit(1).truncationMode(.middle)
                } icon: {
                    Image(systemName: !step.ok ? "exclamationmark.triangle" : step.changes ? "pencil" : "eye")
                        .foregroundStyle(!step.ok ? Neon.red : step.changes ? Neon.peach : Neon.lilac)
                }
                .foregroundStyle(.secondary)
                .accessibilityLabel(step.ok ? step.label : "\(step.label): non riuscito")
            }
        }
        .padding(.leading, 6)
    }
}
#endif
