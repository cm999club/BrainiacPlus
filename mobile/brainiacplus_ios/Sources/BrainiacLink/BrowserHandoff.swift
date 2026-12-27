import Foundation

// Il passaggio di controllo del browser (spec 2026-12-27-browser-handoff):
// l'agente si ferma dove serve la persona, lei usa la pagina del computer da
// qui e la restituisce. Solo Foundation, così si prova con `swift test`.

/// L'agente passa il browser alla persona: su che sito, e se la pagina si può
/// usare anche da questo telefono.
public struct PhoneHandoffItem: Equatable, Sendable {
    public let site: String
    public let remote: Bool

    public init(site: String, remote: Bool) {
        self.site = site
        self.remote = remote
    }

    public static func parse(_ raw: LinkJSON?) -> PhoneHandoffItem? {
        guard case .object? = raw else { return nil }
        return PhoneHandoffItem(site: raw?["site"]?.string ?? "", remote: raw?["remote"]?.bool == true)
    }
}

/// Una foto della pagina del computer (`browser.view`, `browser.input`): i
/// tocchi si mandano nelle misure `width` × `height`.
public struct PhoneBrowserPage: Equatable, Sendable {
    public let jpeg: Data
    public let width: Double
    public let height: Double
    public let site: String
    public let secure: Bool
    /// Sotto il cursore: `password`, `text` o niente.
    public let field: String?

    public static func parse(_ result: LinkJSON) -> PhoneBrowserPage? {
        guard let text = result["jpeg"]?.string, let jpeg = Data(base64Encoded: text),
              case .number(let width)? = result["width"], case .number(let height)? = result["height"],
              width > 0, height > 0
        else { return nil }
        return PhoneBrowserPage(
            jpeg: jpeg, width: width, height: height,
            site: result["site"]?.string ?? "",
            secure: result["secure"]?.bool == true,
            field: result["field"]?.string
        )
    }
}

/// Quello che il telefono può fare sulla pagina.
public enum BrowserTouch: Equatable, Sendable {
    case tap(x: Double, y: Double)
    case text(String)
    case key(String)
    case scroll(Double)
    case back

    public func params(id: String) -> [String: LinkJSON] {
        var params: [String: LinkJSON] = ["id": .string(id)]
        switch self {
        case .tap(let x, let y):
            params["kind"] = .string("tap")
            params["x"] = .number(x)
            params["y"] = .number(y)
        case .text(let text):
            params["kind"] = .string("text")
            params["text"] = .string(text)
        case .key(let key):
            params["kind"] = .string("key")
            params["key"] = .string(key)
        case .scroll(let dy):
            params["kind"] = .string("scroll")
            params["dy"] = .number(dy)
        case .back:
            params["kind"] = .string("back")
        }
        return params
    }
}

/// Le parole del passaggio. `giveBack` e `notNow` sono anche le etichette che
/// il computer aspetta come risposta (`kHandoffReturn`, `kHandoffDecline`).
public enum HandoffCopy {
    public static let take = "Prendi il controllo"
    public static let giveBack = "Restituisci il controllo"
    public static let notNow = "Non adesso"
    public static let onComputerOnly =
        "Questa pagina si usa solo dal computer. Quando hai finito lì, puoi restituire il controllo anche da qui."
    public static let privateText =
        "Quello che scrivi va solo nella pagina: non passa dalla chat né dall'AI."
    public static let notSecure = "Pagina non cifrata: non scrivere password."
    public static let typeHint = "Scrivi nel campo scelto"
    public static let secretHint = "Password o codice"
    public static let page = "Pagina del computer. Tocca dove vuoi cliccare."
}
