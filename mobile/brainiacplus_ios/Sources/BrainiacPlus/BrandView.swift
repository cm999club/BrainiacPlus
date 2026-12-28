// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import Observation
import SwiftUI
import UIKit

/// Il brand di un progetto mentre lo si modifica: quello che c'è sul
/// computer, la copia che si vede, il salvataggio da solo e «Annulla».
@MainActor
@Observable
final class BrandDesk {
    private(set) var brand: PhoneBrand?
    /// Quello che si vede e si modifica.
    var draft: PhoneIdentityItem? {
        didSet { if draft != oldValue, !seeding { edited() } }
    }
    /// Il motivo per cui la pagina non si legge, quando non c'è altro.
    private(set) var failure: String?
    private(set) var saveFailure: String?
    private(set) var saving = false
    /// Il computer aveva cambiato altro: le modifiche di qui sono rimaste.
    private(set) var merged = false
    private(set) var undo: [PhoneIdentityItem] = []
    /// Le immagini chieste al computer; dentro nil quando non si aprono.
    private(set) var pictures: [String: UIImage?] = [:]

    @ObservationIgnored private let project: PhoneProjectItem
    @ObservationIgnored private let session: SessionClient
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var seeding = false

    /// Quanto si aspetta dopo l'ultima modifica prima di mandarla.
    private static let pause: Duration = .milliseconds(900)

    init(project: PhoneProjectItem, session: SessionClient) {
        self.project = project
        self.session = session
    }

    var canEdit: Bool { brand?.canEdit ?? false }

    var changes: [String: LinkJSON] {
        guard let before = brand?.identity, let draft else { return [:] }
        return PhoneBrandEdit.changes(from: before, to: draft)
    }

    var valid: Bool { draft.map(PhoneBrandEdit.valid) ?? false }

    // MARK: Leggere

    func load() async {
        do {
            let fresh = try await fetch()
            // Una modifica non ancora partita resta.
            take(fresh, keeping: canEdit ? changes : [:])
            failure = nil
            await loadPictures()
        } catch {
            failure = Self.reason(error)
        }
    }

    private func fetch() async throws -> PhoneBrand {
        let params: [String: LinkJSON] = ["project": .string(project.path)]
        do {
            return PhoneBrand.parse(try await session.call("project.brand", params))
        } catch let old as SessionClient.CallFailure where old.error.code == "unknownMethod" {
            // Un computer più vecchio: quello che sa dire.
            return PhoneBrand.older(try await session.call("project.identity", params))
        }
    }

    private func take(_ fresh: PhoneBrand, keeping pending: [String: LinkJSON] = [:]) {
        brand = fresh
        seed(fresh.identity.map { PhoneBrandEdit.merged(pending, on: $0) })
        if !pending.isEmpty { plan() }
    }

    private func seed(_ item: PhoneIdentityItem?) {
        seeding = true
        draft = item
        seeding = false
    }

    private func loadPictures() async {
        guard let brand else { return }
        if brand.complete {
            for file in brand.logos.files + brand.graphics.files { await picture(file) }
        } else {
            await session.loadLogo(of: project)
        }
    }

    /// Una alla volta e una volta sola: ognuna la decodifica il computer.
    private func picture(_ file: PhoneBrandFile) async {
        guard pictures[file.path] == nil, !Task.isCancelled else { return }
        guard let image = await Self.image(file, large: false, of: project, session) else { return }
        pictures[file.path] = .some(image)
    }

    /// Fuori nil: il computer non ha risposto. Dentro nil: non si apre.
    static func image(
        _ file: PhoneBrandFile, large: Bool, of project: PhoneProjectItem, _ session: SessionClient
    ) async -> UIImage?? {
        var params: [String: LinkJSON] = ["project": .string(project.path), "path": .string(file.path)]
        if large { params["large"] = .bool(true) }
        guard let answer = try? await session.call("project.brand.image", params) else { return nil }
        return .some(SessionResults.brandImage(from: answer).flatMap { UIImage(data: $0.bytes) })
    }

    /// Il logo principale.
    var logo: UIImage? {
        if let main = brand?.logos.files.first(where: { $0.main }) { return pictures[main.path] ?? nil }
        return (session.logos[project.path] ?? nil).flatMap { UIImage(data: $0.bytes) }
    }

    // MARK: Salvare

    private func edited() {
        saveFailure = nil
        merged = false
        plan()
    }

    private func plan() {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: Self.pause)
            guard !Task.isCancelled else { return }
            // In un compito a parte: chi scrive ancora ferma l'attesa, non
            // una richiesta già partita.
            Task { await self?.save() }
        }
    }

    /// `suggest`: il computer trova gli altri colori partendo dal primario.
    func save(suggest: Bool = false, remember: Bool = true, again: Bool = true) async {
        timer?.cancel()
        guard !saving, canEdit, valid, let sent = draft, let before = brand?.identity else { return }
        var set = changes
        if suggest { set["suggest"] = .bool(true) }
        guard !set.isEmpty else { return }
        saving = true
        saveFailure = nil
        var retry = false
        do {
            let fresh = PhoneBrand.parse(try await send(set))
            if remember { undo = Array((undo + [before]).suffix(20)) }
            brand = fresh
            if draft == sent {
                seed(fresh.identity)
            } else {
                // Scritto altro intanto: parte dopo, sopra quello salvato.
                plan()
            }
        } catch let refused as SessionClient.CallFailure where refused.error.code == "changed" && again {
            retry = await joinTheComputer()
        } catch {
            saveFailure = Self.reason(error)
        }
        saving = false
        if retry { await save(suggest: suggest, remember: remember, again: false) }
    }

    private func send(_ set: [String: LinkJSON]) async throws -> LinkJSON {
        try await session.call("project.brand.set", [
            "project": .string(project.path),
            "rev": brand?.rev.map(LinkJSON.string) ?? .null,
            "set": .object(set),
        ])
    }

    /// Il file è cambiato sul computer: si rilegge, e le modifiche di qui
    /// tornano sopra, campo per campo.
    private func joinTheComputer() async -> Bool {
        do {
            let fresh = try await fetch()
            undo = []
            take(fresh, keeping: changes)
            timer?.cancel()
            merged = true
            return true
        } catch {
            saveFailure = Self.reason(error)
            return false
        }
    }

    func undoLast() async {
        guard !saving, let last = undo.popLast() else { return }
        seed(last)
        await save(remember: false)
    }

    /// Un nome e un colore bastano per cominciare: gli altri li trova il
    /// computer.
    func create() async {
        guard !saving, canEdit, brand?.identity == nil else { return }
        saving = true
        do {
            take(PhoneBrand.parse(try await send([
                "name": .string(String(project.name.prefix(PhoneBrandEdit.maxName))),
                "primary": .string("#6366F1"),
            ])))
        } catch {
            saveFailure = Self.reason(error)
        }
        saving = false
    }

    private static func reason(_ error: Error) -> String {
        (error as? SessionClient.CallFailure)?.error.reason ?? LinkCopy.lostLink
    }
}

/// Il brand del progetto: si vede com'è e se ne cambiano nome, frase, colori,
/// temi e caratteri. Loghi e grafiche si guardano; aggiungerli e «Applica»
/// restano sul computer.
struct BrandView: View {
    enum Part: String { case brand, colours, fonts, logo, graphics }

    let project: PhoneProjectItem
    let session: SessionClient

    @Environment(Router.self) private var router
    @State private var desk: BrandDesk
    @State private var part = Part.brand
    @State private var asking = false

    init(project: PhoneProjectItem, session: SessionClient) {
        self.project = project
        self.session = session
        _desk = State(initialValue: BrandDesk(project: project, session: session))
        #if DEBUG
        // Le foto della CI: la parte da mostrare sta nel nome della pagina.
        if let wanted = ProcessInfo.processInfo.environment["BRAINIAC_DEMO_ROUTE"]?.split(separator: "-").last,
           let part = Part(rawValue: String(wanted)) {
            _part = State(initialValue: part)
        }
        #endif
    }

    var body: some View {
        Page(title: "Brand", subtitle: project.name, column: 860, refresh: { await desk.load() }) {
            if let brand = desk.brand {
                notices(brand)
                if let item = desk.draft {
                    GlassPicker(
                        options: [
                            (Part.brand, "Brand"), (.colours, "Colori"), (.fonts, "Caratteri"),
                            (.logo, "Logo"), (.graphics, "Grafiche"),
                        ],
                        selection: $part)
                    switch part {
                    case .brand: overview(item, brand)
                    case .colours: colours(item, brand)
                    case .fonts: fonts(item)
                    case .logo: logo(item, brand)
                    case .graphics: graphics(brand)
                    }
                } else if !brand.unreadable {
                    empty
                }
            } else if let failure = desk.failure {
                Warning(text: failure)
                Button("Riprova") { Task { await desk.load() } }.buttonStyle(.neon(.quiet, .small))
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if desk.canEdit, desk.draft != nil { state }
        }
        .task(id: session.isOpen) { if session.isOpen { await desk.load() } }
        // Chiusa prima del salvataggio: la modifica parte lo stesso.
        .onDisappear { Task { [desk] in await desk.save() } }
    }

    // MARK: La cornice

    @ViewBuilder private func notices(_ brand: PhoneBrand) -> some View {
        if brand.unreadable {
            Warning(text: "Il file del brand non si legge: sistemalo sul computer.")
        } else if !brand.canEdit {
            Hint(text: "Da qui il brand si guarda soltanto: per cambiarlo aggiorna BrainiacPlus sul computer.")
        }
        if desk.merged {
            Hint(text: "Intanto il brand era cambiato sul computer: ho tenuto tutte e due le modifiche.")
        }
    }

    private var empty: some View {
        GlassSection(title: "Questo progetto non ha ancora un brand", symbol: "sparkles") {
            Hint(text: "Un nome, un logo, i colori e i caratteri: poi il progetto e l'agente usano sempre quelli.")
            if desk.canEdit {
                Button { Task { await desk.create() } } label: { Label("Crea il brand", systemImage: "plus") }
                    .buttonStyle(.neon(.warm, .large, wide: true))
                    .disabled(desk.saving || !session.isOpen)
            }
            if let failure = desk.saveFailure { Warning(text: failure) }
        }
    }

    /// Com'è il salvataggio, e «Annulla».
    private var state: some View {
        HStack(spacing: 12) {
            if let failure = desk.saveFailure {
                Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Neon.red)
            } else if !desk.valid {
                Label("Serve un nome", systemImage: "pencil").foregroundStyle(Neon.amber)
            } else if desk.saving || !desk.changes.isEmpty {
                Label("Salvo…", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
            } else {
                Label("Tutto salvato", systemImage: "checkmark.circle").foregroundStyle(Neon.green)
            }
            Spacer(minLength: 8)
            if desk.saveFailure != nil {
                Button("Riprova") { Task { await desk.save() } }.buttonStyle(.neon())
            } else if !desk.undo.isEmpty {
                Button { Task { await desk.undoLast() } } label: {
                    Label("Annulla", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.neon())
                .disabled(desk.saving)
            }
        }
        .font(.subheadline.weight(.semibold))
        .frame(minHeight: 44)
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        // Un fondo suo, quasi pieno: sotto scorre il testo della pagina.
        .background(
            Color(red: 0.06, green: 0.04, blue: 0.14).opacity(0.94),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .readableColumn(860)
        .overNight()
    }

    /// Un campo della copia che si modifica.
    private func field<Value: Sendable>(
        _ path: WritableKeyPath<PhoneIdentityItem, Value> & Sendable, _ item: PhoneIdentityItem
    ) -> Binding<Value> {
        Binding(get: { desk.draft?[keyPath: path] ?? item[keyPath: path] }, set: { desk.draft?[keyPath: path] = $0 })
    }

    // MARK: Brand

    @ViewBuilder private func overview(_ item: PhoneIdentityItem, _ brand: PhoneBrand) -> some View {
        hero(item)
        if desk.canEdit {
            GlassSection(title: "Nome", symbol: "pencil") {
                labelled("Nome") {
                    TextField("Nome", text: field(\.name, item)).submitLabel(.done).fieldGlass()
                }
                labelled("Tagline") {
                    TextField("Una frase breve", text: field(\.tagline, item), axis: .vertical)
                        .lineLimit(1...3)
                        .fieldGlass()
                }
                if item.tagline.count > PhoneBrandEdit.maxTagline {
                    Warning(text: "La tagline può avere al massimo \(PhoneBrandEdit.maxTagline) lettere.")
                }
                Button {
                    ask("Leggi il progetto e proponi tre tagline per «\(item.name)», ognuna sotto i 60 caratteri, con una riga sul perché.")
                } label: { Label("Chiedi tre tagline", systemImage: "sparkles") }
                    .buttonStyle(.neon(.quiet, .regular, wide: true))
                    .disabled(asking)
            }
        }
        GlassSection(title: "Come si vede", symbol: "eye") { samples(item) }
        if brand.complete {
            GlassSection(title: "Fallo usare all'agente", symbol: "person.2") {
                Hint(text: "Scrivo la richiesta nella chat: la leggi e la mandi tu.")
                NavigationRow(symbol: "photo", title: "Un post per i social", line: "") {
                    ask("Prepara un post per i social con il brand di questo progetto: usa il logo, i colori e i caratteri del kit.")
                }
                GlassDivider()
                NavigationRow(symbol: "globe", title: "Una pagina di presentazione", line: "") {
                    ask("Crea una pagina di presentazione di questo progetto con il suo brand: logo, colori, caratteri e tagline del kit.")
                }
                GlassDivider()
                NavigationRow(symbol: "magnifyingglass", title: "Controlla se il progetto segue il brand", line: "") {
                    ask("Controlla dove il progetto non segue il suo brand (colori, caratteri, logo, nome) e dimmi cosa cambieresti, senza modificare niente.")
                }
            }
            GlassSection(title: "Usa", symbol: "square.and.arrow.down") {
                Hint(text: "\(applied(brand.applied)). Per scriverlo nei file del progetto usa «Applica» sul computer.")
            }
        }
    }

    private func applied(_ state: String) -> String {
        switch state {
        case "never": return "Non ancora nel progetto"
        case "stale": return "Modifiche non ancora nel progetto"
        case "done": return "Già nel progetto"
        default: return "Qui non ci sono file da scrivere"
        }
    }

    private func labelled<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            content().accessibilityLabel(title)
        }
    }

    /// Il brand com'è: il logo, il nome e i tre colori.
    private func hero(_ item: PhoneIdentityItem) -> some View {
        let dark = item.schemes != "light"
        let ground = (dark ? item.background?.dark : item.background?.light) ?? "#140A2E"
        let ink = (dark ? item.text?.dark : item.text?.light) ?? PhoneBrandEdit.ink(on: ground)
        return VStack(spacing: 0) {
            HStack(spacing: 16) {
                if let logo = desk.logo {
                    Image(uiImage: logo).resizable().scaledToFit().frame(width: 76, height: 76)
                        .accessibilityLabel("Logo di \(item.name)")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.largeTitle.weight(.heavy)).lineLimit(2).minimumScaleFactor(0.6)
                    if !item.tagline.isEmpty { Text(item.tagline).font(.title3).opacity(0.86) }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(colour(ink))
            .padding(20)
            HStack(spacing: 0) {
                ForEach(Array([item.primary, item.secondary, item.accent].compactMap { $0 }.enumerated()), id: \.offset) {
                    colour($0.element)
                }
            }
            .frame(height: 12)
            .accessibilityHidden(true)
        }
        .background(colour(ground))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 1)
        }
    }

    private func colour(_ hex: String) -> Color { Color(hexText: hex) ?? .gray }

    /// Titolo, testo e pulsanti coi colori del brand, in ogni tema che usa.
    @ViewBuilder private func samples(_ item: PhoneIdentityItem) -> some View {
        if item.schemes != "dark" {
            sample(item, "Tema chiaro", item.background?.light, item.surface?.light, item.text?.light)
        }
        if item.schemes != "light" {
            sample(item, "Tema scuro", item.background?.dark, item.surface?.dark, item.text?.dark)
        }
    }

    private func sample(
        _ item: PhoneIdentityItem, _ title: String, _ ground: String?, _ surface: String?, _ text: String?
    ) -> some View {
        let accent = item.accent ?? item.primary
        return VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold))
            VStack(alignment: .leading, spacing: 8) {
                Text("Un titolo di prova").font(.title3.bold())
                Text("Così si legge un testo con questi colori.").font(.subheadline)
                HStack(spacing: 8) {
                    pill("Pulsante", item.primary)
                    pill("Novità", accent)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(colour(surface ?? "#FFFFFF"), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .foregroundStyle(colour(text ?? "#000000"))
        .padding(14)
        .background(colour(ground ?? "#FFFFFF"), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func pill(_ text: String, _ hex: String) -> some View {
        Text(text)
            .font(.subheadline.bold())
            .foregroundStyle(colour(PhoneBrandEdit.ink(on: hex)))
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(colour(hex), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    /// Una chat nuova del progetto con la richiesta già scritta: la manda la
    /// persona.
    private func ask(_ prompt: String) {
        guard !asking else { return }
        asking = true
        Task {
            defer { asking = false }
            guard let chat = await session.newChat(in: project.path) else { return }
            router.open(.chat(OpenedChat(ref: chat, title: "Brand", draft: prompt)))
        }
    }

    // MARK: Colori

    @ViewBuilder private func colours(_ item: PhoneIdentityItem, _ brand: PhoneBrand) -> some View {
        GlassSection(title: "Palette", symbol: "paintpalette", trailing: { grade(brand) }) {
            group(nil) {
                ColourField(title: "Primario", hex: optional(\.primary, item))
                ColourField(title: "Secondario", hex: field(\.secondary, item), removable: true)
                ColourField(title: "Accento", hex: field(\.accent, item), removable: true)
            }
            if item.schemes != "dark" { theme("Tema chiaro", \.light, item) }
            if item.schemes != "light" { theme("Tema scuro", \.dark, item) }
            if desk.canEdit {
                Button { Task { await desk.save(suggest: true) } } label: {
                    Label("Suggerisci dal primario", systemImage: "wand.and.stars")
                }
                .buttonStyle(.neon(.quiet, .regular, wide: true))
                .disabled(desk.saving)
            }
        }
        .allowsHitTesting(desk.canEdit)
        GlassSection(title: "Temi", symbol: "circle.lefthalf.filled") {
            Flow {
                ForEach([("both", "Chiaro e scuro"), ("light", "Solo chiaro"), ("dark", "Solo scuro")], id: \.0) { choice in
                    ChoiceChip(title: choice.1, selected: item.schemes == choice.0) { desk.draft?.schemes = choice.0 }
                }
            }
        }
        .allowsHitTesting(desk.canEdit)
        GlassSection(title: "Come si vede", symbol: "eye") { samples(item) }
    }

    /// Quanto si legge il testo, misurato dal computer sull'ultimo salvato.
    @ViewBuilder private func grade(_ brand: PhoneBrand) -> some View {
        switch brand.contrast {
        case "aaa"?: Tag(text: "Si legge bene (AAA)", tint: Neon.green)
        case "aa"?: Tag(text: "Si legge bene (AA)", tint: Neon.green)
        case nil: EmptyView()
        default: Tag(text: "Testo poco leggibile", tint: Neon.amber)
        }
    }

    private func theme(
        _ title: String, _ side: WritableKeyPath<PhoneIdentityPairItem, String> & Sendable, _ item: PhoneIdentityItem
    ) -> some View {
        group(title) {
            ColourField(title: "Sfondo", hex: pair(\.background, side, item))
            ColourField(title: "Superficie", hex: pair(\.surface, side, item))
            ColourField(title: "Testo", hex: pair(\.text, side, item))
        }
    }

    private func group<Fields: View>(_ title: String?, @ViewBuilder _ fields: () -> Fields) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title).font(.subheadline.weight(.semibold)) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12, alignment: .top)], spacing: 14) {
                fields()
            }
        }
    }

    /// Un colore che c'è sempre, per un campo che ne accetta anche nessuno.
    private func optional(
        _ path: WritableKeyPath<PhoneIdentityItem, String> & Sendable, _ item: PhoneIdentityItem
    ) -> Binding<String?> {
        Binding(
            get: { desk.draft?[keyPath: path] ?? item[keyPath: path] },
            set: { if let hex = $0 { desk.draft?[keyPath: path] = hex } })
    }

    private func pair(
        _ path: WritableKeyPath<PhoneIdentityItem, PhoneIdentityPairItem?> & Sendable,
        _ side: WritableKeyPath<PhoneIdentityPairItem, String> & Sendable, _ item: PhoneIdentityItem
    ) -> Binding<String?> {
        Binding(
            get: { (desk.draft ?? item)[keyPath: path]?[keyPath: side] },
            set: { hex in
                guard let hex, var next = desk.draft?[keyPath: path] else { return }
                next[keyPath: side] = hex
                desk.draft?[keyPath: path] = next
            })
    }

    // MARK: Caratteri

    @ViewBuilder private func fonts(_ item: PhoneIdentityItem) -> some View {
        if desk.canEdit {
            GlassSection(title: "Abbinamenti pronti", symbol: "sparkles") {
                Hint(text: "Tre famiglie che stanno bene insieme, con un tocco.")
                ForEach(PhoneBrandEdit.pairings) { pairing in
                    let chosen = item.fontDisplay == pairing.display && item.fontBody == pairing.body
                        && item.fontMono == pairing.mono
                    Button {
                        guard var next = desk.draft else { return }
                        next.fontDisplay = pairing.display
                        next.fontBody = pairing.body
                        next.fontMono = pairing.mono
                        desk.draft = next
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(pairing.title).font(.headline)
                                Text("\(pairing.display) · \(pairing.body) · \(pairing.mono)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            if chosen { Image(systemName: "checkmark.circle.fill").foregroundStyle(Neon.green) }
                        }
                        .multilineTextAlignment(.leading)
                        .padding(14)
                        .glass(radius: 18, stroke: chosen ? Neon.violet : .white.opacity(0.18))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
        font("Titoli", "Nome, titoli e numeri grandi", "textformat.size", \.fontDisplay, item)
        font("Testo", "Tutto quello che si legge", "text.alignleft", \.fontBody, item)
        font("Codice", "Codice e dati", "chevron.left.forwardslash.chevron.right", \.fontMono, item)
    }

    private func font(
        _ title: String, _ hint: String, _ symbol: String,
        _ path: WritableKeyPath<PhoneIdentityItem, String?> & Sendable, _ item: PhoneIdentityItem
    ) -> some View {
        GlassSection(title: title, symbol: symbol) {
            Hint(text: hint)
            if desk.canEdit {
                TextField("Il nome del carattere", text: Binding(
                    get: { (desk.draft ?? item)[keyPath: path] ?? "" },
                    set: { desk.draft?[keyPath: path] = $0.isEmpty ? nil : $0 }))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .fieldGlass()
                    .accessibilityLabel(title)
            } else {
                Text(item[keyPath: path] ?? "Non scelto").font(.headline)
            }
        }
    }

    // MARK: Logo e grafiche

    @ViewBuilder private func logo(_ item: PhoneIdentityItem, _ brand: PhoneBrand) -> some View {
        if let logo = desk.logo {
            GlassSection(title: "Dove funziona", symbol: "eye") {
                Hint(text: "Se su uno sfondo sparisce, aggiungi una variante.")
                HStack(spacing: 12) {
                    ForEach(
                        [("Sul bianco", "#FFFFFF"), ("Sul nero", "#0B0B12"), ("Sul tuo colore", item.primary)], id: \.0
                    ) { ground in
                        VStack(spacing: 8) {
                            Image(uiImage: logo).resizable().scaledToFit().padding(16)
                                .frame(maxWidth: .infinity)
                                .aspectRatio(1, contentMode: .fit)
                                .background(colour(ground.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .accessibilityHidden(true)
                            Text(ground.0).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        if brand.logos.files.isEmpty {
            if desk.logo == nil { Hint(text: "Nessun logo. Per aggiungerlo usa la pagina Brand sul computer.") }
        } else {
            grid("Varianti del logo", "seal", brand.logos, cover: false)
        }
    }

    @ViewBuilder private func graphics(_ brand: PhoneBrand) -> some View {
        if brand.graphics.files.isEmpty {
            Hint(text: "Nessuna grafica. Per aggiungerne usa la pagina Brand sul computer.")
        } else {
            grid("Grafiche", "photo.on.rectangle", brand.graphics, cover: true)
        }
    }

    @ViewBuilder private func grid(_ title: String, _ symbol: String, _ files: PhoneBrandFiles, cover: Bool) -> some View {
        GlassSection(title: title, symbol: symbol, trailing: { Tag(text: "\(files.count)") }) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12, alignment: .top)], spacing: 14) {
                ForEach(files.files) { file in
                    Button { router.open(.brandPicture(project, file)) } label: { card(file, cover: cover) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(file.main ? "\(file.name), principale" : file.name)
                }
            }
        }
        if files.count > files.files.count {
            Hint(text: "Altri \(files.count - files.files.count) si vedono sul computer.")
        }
        Hint(text: "Per aggiungerne altri usa la pagina Brand sul computer.")
    }

    private func card(_ file: PhoneBrandFile, cover: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            // Un grigio di mezzo: un logo bianco e uno nero si vedono.
            Color(hex: 0x8E8AA6)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let known = desk.pictures[file.path] {
                        if let image = known {
                            Image(uiImage: image).resizable().aspectRatio(contentMode: cover ? .fill : .fit)
                                .padding(cover ? 0 : 18)
                        } else {
                            Image(systemName: "photo").font(.title).foregroundStyle(.white.opacity(0.7))
                        }
                    }
                }
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(file.main ? .white : .white.opacity(0.3), lineWidth: file.main ? 2.5 : 1)
                }
                .contentShape(shape)
            Text(file.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            if file.main { Text("Principale").font(.caption).foregroundStyle(Neon.green) }
        }
    }
}

/// Un colore: il campione, che apre la scelta di Apple, e il suo codice da
/// scrivere a mano.
private struct ColourField: View {
    let title: String
    @Binding var hex: String?
    var removable = false

    @State private var text = ""
    @FocusState private var writing: Bool

    private var wrong: Bool { !text.isEmpty && PhoneBrandEdit.hex(text) == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 4)
                if removable, hex != nil {
                    Button { hex = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Togli \(title.lowercased())")
                }
            }
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(hex.flatMap { Color(hexText: $0) } ?? .white.opacity(0.06))
                .frame(height: 60)
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(.white.opacity(0.25), lineWidth: 1)
                }
                .overlay(alignment: .bottomTrailing) {
                    ColorPicker(title, selection: picked, supportsOpacity: false)
                        .labelsHidden()
                        .padding(8)
                }
            TextField("#RRGGBB", text: $text)
                .font(.subheadline.monospaced())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.characters)
                .submitLabel(.done)
                .focused($writing)
                .fieldGlass(radius: 14)
                .overlay {
                    if wrong {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Neon.red, lineWidth: 1.5)
                    }
                }
                .accessibilityLabel("Codice di \(title.lowercased())")
        }
        .onAppear { text = hex ?? "" }
        .onChange(of: hex) { _, now in if !writing { text = now ?? "" } }
        .onChange(of: text) { _, now in
            if writing, let good = PhoneBrandEdit.hex(now), good != hex { hex = good }
        }
        // Un codice lasciato a metà torna quello di prima.
        .onChange(of: writing) { _, now in if !now { text = hex ?? "" } }
    }

    private var picked: Binding<Color> {
        Binding(
            get: { hex.flatMap { Color(hexText: $0) } ?? .white },
            set: { if let good = $0.hexText { hex = good } })
    }
}

private extension Color {
    /// `#RRGGBB` in sRGB; un colore più acceso di sRGB si ferma al bordo.
    var hexText: String? {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        let parts = [red, green, blue].map { Int((min(1, max(0, $0)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}

/// Un logo o una grafica in grande, da ingrandire con due dita.
struct BrandPictureView: View {
    let project: PhoneProjectItem
    let file: PhoneBrandFile
    let session: SessionClient

    /// Fuori nil: in arrivo. Dentro nil: non si apre qui.
    @State private var image: UIImage??
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        Page(title: file.name, column: 860) {
            if let known = image {
                if let picture = known {
                    Image(uiImage: picture).resizable().scaledToFit()
                        .scaleEffect(min(6, max(1, zoom * pinch)))
                        .frame(maxWidth: .infinity)
                        .padding(16)
                        .background(Color(hex: 0x8E8AA6))
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .gesture(
                            MagnifyGesture()
                                .updating($pinch) { value, state, _ in state = value.magnification }
                                .onEnded { zoom = min(6, max(1, zoom * $0.magnification)) }
                        )
                        .onTapGesture(count: 2) { zoom = 1 }
                        .accessibilityLabel(file.name)
                } else {
                    Warning(text: "Questa immagine non si apre qui: guardala sul computer.")
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            }
        }
        .task(id: session.isOpen) {
            guard session.isOpen, image == nil else { return }
            image = .some(await BrandDesk.image(file, large: true, of: project, session) ?? nil)
        }
    }
}
#endif
