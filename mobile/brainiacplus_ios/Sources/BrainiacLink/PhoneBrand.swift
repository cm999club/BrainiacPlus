import Foundation

// Il brand di un progetto per la pagina «Brand»: `project.brand`,
// `project.brand.image` e `project.brand.set`. Le forme sono le fixture
// `session_project_brand` e `session_project_brand_set`, che leggono anche i
// test Dart; le regole sono quelle di `phone_brand_models.dart`.

/// Un file del brand: il percorso che il computer riconosce, e il nome.
public struct PhoneBrandFile: Hashable, Sendable, Identifiable {
    public let path: String
    public let name: String
    /// Il logo principale.
    public let main: Bool

    public var id: String { path }

    public init(path: String, name: String, main: Bool = false) {
        self.path = path
        self.name = name
        self.main = main
    }

    static func parse(_ raw: LinkJSON) -> PhoneBrandFile? {
        guard let path = raw["path"]?.string, let name = raw["name"]?.string else { return nil }
        return PhoneBrandFile(path: path, name: name, main: raw["main"]?.bool == true)
    }
}

public struct PhoneBrandFiles: Equatable, Sendable {
    /// Quanti sono sul computer: `files` può averne di meno.
    public let count: Int
    public let files: [PhoneBrandFile]

    public init(count: Int = 0, files: [PhoneBrandFile] = []) {
        self.count = count
        self.files = files
    }

    static func parse(_ raw: LinkJSON?) -> PhoneBrandFiles {
        let files = (raw?["files"]?.array ?? []).compactMap(PhoneBrandFile.parse)
        return PhoneBrandFiles(count: raw?["count"]?.int ?? files.count, files: files)
    }
}

/// Il brand come sta sul computer.
public struct PhoneBrand: Equatable, Sendable {
    public var identity: PhoneIdentityItem?
    /// Quale versione del file si è letta: torna al computer a ogni modifica.
    public var rev: String?
    public var canEdit = false
    /// Il file c'è ma non si legge: non ci si scrive sopra.
    public var unreadable = false
    /// Quanto si legge il testo sui suoi sfondi: `aaa`, `aa`, o niente di buono.
    public var contrast: String?
    public var applied = "nothing"
    public var logos = PhoneBrandFiles()
    public var graphics = PhoneBrandFiles()
    /// Falso da un computer che non conosce `project.brand`: i file non si sanno.
    public var complete = true

    public init() {}

    public static func parse(_ raw: LinkJSON) -> PhoneBrand {
        var brand = PhoneBrand()
        brand.identity = PhoneIdentityItem.parse(raw["identity"])
        brand.rev = raw["rev"]?.string
        brand.unreadable = raw["unreadable"]?.bool == true
        brand.canEdit = raw["canEdit"]?.bool == true && !brand.unreadable
        brand.contrast = raw["contrast"]?.string
        brand.applied = raw["applied"]?.string ?? "nothing"
        brand.logos = PhoneBrandFiles.parse(raw["logos"])
        brand.graphics = PhoneBrandFiles.parse(raw["graphics"])
        return brand
    }

    /// La risposta di `project.identity`, da un computer più vecchio.
    public static func older(_ raw: LinkJSON) -> PhoneBrand {
        var brand = PhoneBrand()
        brand.identity = PhoneIdentityItem.parse(raw["identity"])
        brand.complete = false
        return brand
    }
}

/// Le modifiche fatte dal telefono.
public enum PhoneBrandEdit {
    /// Gli stessi limiti di `ProjectIdentity`.
    public static let maxName = 60
    public static let maxTagline = 80

    /// Tre famiglie che stanno bene insieme: titoli, testo e codice. Le stesse
    /// di `BrandFontCatalogue.pairings`.
    public static let pairings = [
        Pairing(id: "modern", title: "Moderno", display: "Space Grotesk", body: "Inter", mono: "JetBrains Mono"),
        Pairing(id: "elegant", title: "Elegante", display: "Playfair Display", body: "Lora", mono: "DM Mono"),
        Pairing(id: "friendly", title: "Amichevole", display: "Poppins", body: "Nunito", mono: "Fira Code"),
    ]

    public struct Pairing: Identifiable, Sendable {
        public let id: String
        public let title: String
        public let display: String
        public let body: String
        public let mono: String
    }

    /// `#RRGGBB` da quello che si scrive, col cancelletto o senza; nil se non è
    /// un colore.
    public static func hex(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return "#" + digits.uppercased()
    }

    /// Bianco o nero, quello che si legge meglio sopra `hex`.
    public static func ink(on hex: String) -> String {
        guard let value = UInt32(hex.dropFirst(), radix: 16) else { return "#FFFFFF" }
        func linear(_ shift: UInt32) -> Double {
            let c = Double((value >> shift) & 0xFF) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let light = 0.2126 * linear(16) + 0.7152 * linear(8) + 0.0722 * linear(0)
        return 1.05 / (light + 0.05) >= (light + 0.05) / 0.05 ? "#FFFFFF" : "#000000"
    }

    /// Il computer lo accetterebbe: c'è un nome, e niente è troppo lungo.
    public static func valid(_ item: PhoneIdentityItem) -> Bool {
        let name = clean(item.name)
        return !name.isEmpty && name.unicodeScalars.count <= maxName
            && clean(item.tagline).unicodeScalars.count <= maxTagline
    }

    /// Quello che `now` ha di diverso da `before`: solo i campi toccati, così
    /// una modifica fatta intanto sul computer a un altro campo resta. Vuoto:
    /// niente da mandare.
    public static func changes(from before: PhoneIdentityItem, to now: PhoneIdentityItem) -> [String: LinkJSON] {
        var set: [String: LinkJSON] = [:]
        if clean(now.name) != before.name { set["name"] = .string(clean(now.name)) }
        if clean(now.tagline) != before.tagline { set["tagline"] = .string(clean(now.tagline)) }
        if now.primary != before.primary { set["primary"] = .string(now.primary) }
        if now.secondary != before.secondary { set["secondary"] = optional(now.secondary) }
        if now.accent != before.accent { set["accent"] = optional(now.accent) }
        if now.schemes != before.schemes { set["schemes"] = .string(now.schemes) }

        var colors: [String: LinkJSON] = [:]
        colors["background"] = pair(before.background, now.background)
        colors["surface"] = pair(before.surface, now.surface)
        colors["text"] = pair(before.text, now.text)
        if !colors.isEmpty { set["colors"] = .object(colors) }

        var fonts: [String: LinkJSON] = [:]
        if font(now.fontDisplay) != before.fontDisplay { fonts["display"] = optional(font(now.fontDisplay)) }
        if font(now.fontBody) != before.fontBody { fonts["body"] = optional(font(now.fontBody)) }
        if font(now.fontMono) != before.fontMono { fonts["mono"] = optional(font(now.fontMono)) }
        if !fonts.isEmpty { set["fonts"] = .object(fonts) }
        return set
    }

    /// `changes` sopra `item`, che il computer ha cambiato intanto.
    public static func merged(_ changes: [String: LinkJSON], on item: PhoneIdentityItem) -> PhoneIdentityItem {
        var next = item
        if let name = changes["name"]?.string { next.name = name }
        if let tagline = changes["tagline"]?.string { next.tagline = tagline }
        if let primary = changes["primary"]?.string { next.primary = primary }
        if let secondary = changes["secondary"] { next.secondary = secondary.string }
        if let accent = changes["accent"] { next.accent = accent.string }
        if let schemes = changes["schemes"]?.string { next.schemes = schemes }
        let colors = changes["colors"]
        next.background = joined(item.background, colors?["background"])
        next.surface = joined(item.surface, colors?["surface"])
        next.text = joined(item.text, colors?["text"])
        let fonts = changes["fonts"]
        if let family = fonts?["display"] { next.fontDisplay = family.string }
        if let family = fonts?["body"] { next.fontBody = family.string }
        if let family = fonts?["mono"] { next.fontMono = family.string }
        return next
    }

    private static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func font(_ family: String?) -> String? {
        let name = clean(family ?? "")
        return name.isEmpty ? nil : name
    }

    private static func optional(_ text: String?) -> LinkJSON {
        text.map(LinkJSON.string) ?? .null
    }

    private static func pair(_ before: PhoneIdentityPairItem?, _ now: PhoneIdentityPairItem?) -> LinkJSON? {
        guard let now, now != before else { return nil }
        var set: [String: LinkJSON] = [:]
        if now.light != before?.light { set["light"] = .string(now.light) }
        if now.dark != before?.dark { set["dark"] = .string(now.dark) }
        return .object(set)
    }

    private static func joined(_ old: PhoneIdentityPairItem?, _ change: LinkJSON?) -> PhoneIdentityPairItem? {
        guard let light = change?["light"]?.string ?? old?.light,
              let dark = change?["dark"]?.string ?? old?.dark
        else { return old }
        return PhoneIdentityPairItem(light: light, dark: dark)
    }
}

public extension SessionResults {
    /// `project.brand.image` risponde `{image: …}`; se non si legge, o è troppo
    /// grande: nil.
    static func brandImage(from result: LinkJSON) -> PhoneLogoItem? {
        PhoneLogoItem.parse(result["image"])
    }
}
