import Foundation

/// Un'app creativa che gira dentro l'iPad: la versione per il web di chi la
/// fa, servita dall'app su `127.0.0.1` e mostrata nella pagina. L'elenco è
/// chiuso: indirizzo, peso e impronta sono scritti qui, quindi si scarica
/// solo quello che è stato controllato.
public struct CraftWebApp: Hashable, Sendable, Identifiable {
    /// Anche il nome della cartella sul dispositivo.
    public let id: String
    public let title: String
    /// Cosa ci si fa, in una riga.
    public let line: String
    public let version: String
    public let licence: String
    /// L'archivio `.zip` della versione per il web.
    public let archive: URL
    public let bytes: Int
    public let sha256: String
    /// La cartella dell'archivio che contiene `index.html`.
    public let root: String
    /// Cartelle che la pagina cerca nel posto sbagliato, e dove sono.
    public let moved: [String: String]

    public static let all: [CraftWebApp] = [
        CraftWebApp(
            id: "photocraft",
            title: "PhotoCraft",
            line: "Foto e livelli: apre anche i PSD",
            version: "0.24.6",
            licence: "MIT o Apache 2.0",
            archive: URL(
                string: "https://github.com/storytold/photocraft/releases/download/v0.24.6/photocraft-web-0.24.6.zip")!,
            bytes: 34_975_205,
            sha256: "70021a1f6c209a2aed6f408faa65baafe6c84981c2ad9200513ebeefaa9348d8",
            root: "photocraft-web-0.24.6",
            // La 0.24.6 importa `app/snippets/…`, ma nel pacchetto la
            // cartella sta fuori da `app/`: senza, la pagina non parte.
            moved: ["app/snippets": "snippets"])
    ]
}

/// Le frasi delle app creative.
public enum CraftCopy {
    public static let title = "App creative"
    public static let intro =
        "Girano dentro l'iPad, senza computer e, una volta scaricate, senza rete."
    public static let download = "Si scarica una volta sola dal sito di chi la fa."
    public static let checking = "Controllo che sia arrivata intera…"
    public static let leaving = "Quello che non hai salvato si perde."
    public static let graphicsLost =
        "L'iPad ha tolto la grafica a quest'app. Riaprila: quello che non era salvato può andare perso."

    public static func about(_ app: CraftWebApp) -> String {
        "Versione \(app.version) · \(ModelsCopy.size(app.bytes)) · Licenza \(app.licence)"
    }
}

/// Un archivio `.zip` letto quanto basta: l'elenco in fondo e il pezzo di
/// ogni file. Niente cifratura né archivi oltre i 4 GB.
public struct ZipArchive: Sendable {
    public struct Entry: Equatable, Sendable {
        public let path: String
        /// 0 = com'è, 8 = deflate.
        public let method: Int
        public let packed: Int
        public let size: Int
        let offset: Int

        public var isFolder: Bool { path.hasSuffix("/") }
    }

    public enum Failure: Error, Equatable {
        case notAnArchive
        /// Un percorso che esce dalla cartella.
        case unsafePath(String)
        case unsupported(String)
    }

    private let data: Data
    public let entries: [Entry]

    public init(_ data: Data) throws {
        self.data = data
        guard let end = Self.end(of: data) else { throw Failure.notAnArchive }
        let count = Self.number(data, end + 10, 2)
        var at = Self.number(data, end + 16, 4)
        var found: [Entry] = []
        for _ in 0..<count {
            guard at + 46 <= data.count, Self.number(data, at, 4) == 0x0201_4B50 else { throw Failure.notAnArchive }
            let name = Self.number(data, at + 28, 2)
            let extra = Self.number(data, at + 30, 2) + Self.number(data, at + 32, 2)
            guard at + 46 + name <= data.count,
                  let path = String(data: Self.slice(data, at + 46, name), encoding: .utf8)
            else { throw Failure.notAnArchive }
            guard Self.isSafe(path) else { throw Failure.unsafePath(path) }
            let entry = Entry(
                path: path, method: Self.number(data, at + 10, 2), packed: Self.number(data, at + 20, 4),
                size: Self.number(data, at + 24, 4), offset: Self.number(data, at + 42, 4))
            let encrypted = Self.number(data, at + 8, 2) & 1 == 1
            guard !encrypted, entry.method == 0 || entry.method == 8 else { throw Failure.unsupported(path) }
            found.append(entry)
            at += 46 + name + extra
        }
        entries = found
    }

    /// I byte di un file com'è nell'archivio, ancora compressi se `method`
    /// è 8.
    public func packed(_ entry: Entry) throws -> Data {
        let at = entry.offset
        guard at + 30 <= data.count, Self.number(data, at, 4) == 0x0403_4B50 else { throw Failure.notAnArchive }
        let start = at + 30 + Self.number(data, at + 26, 2) + Self.number(data, at + 28, 2)
        guard start + entry.packed <= data.count else { throw Failure.notAnArchive }
        return Self.slice(data, start, entry.packed)
    }

    /// Dentro la cartella e basta: niente radice, niente `..`.
    static func isSafe(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0") else { return false }
        return !path.split(separator: "/").contains { $0 == ".." || $0 == "." }
    }

    /// L'elenco sta in fondo, prima di un commento lungo al massimo 64 KB.
    private static func end(of data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        let last = data.count - 22
        return stride(from: last, through: max(0, last - 0xFFFF), by: -1)
            .first { number(data, $0, 4) == 0x0605_4B50 }
    }

    /// I numeri di uno zip sono scritti dal byte più piccolo.
    private static func number(_ data: Data, _ at: Int, _ width: Int) -> Int {
        let start = data.startIndex + at
        return (0..<width).reduce(0) { $0 | Int(data[start + $1]) << (8 * $1) }
    }

    private static func slice(_ data: Data, _ at: Int, _ count: Int) -> Data {
        let start = data.startIndex + at
        return data.subdata(in: start..<(start + count))
    }
}

/// Un sito di soli file, come lo serve l'app su `127.0.0.1`: capisce una
/// richiesta e dice quale file mandare.
public struct LocalSite: Sendable {
    public enum Reply: Equatable, Sendable {
        /// Il percorso dentro la cartella del sito, e il suo tipo.
        case file(path: String, type: String, bodyWanted: Bool)
        /// Uno stato HTTP e basta.
        case status(Int)
    }

    /// Una richiesta più lunga di così non è di una nostra pagina.
    public static let longestRequest = 16_384

    private let port: UInt16
    private let moved: [String: String]

    public init(port: UInt16, moved: [String: String] = [:]) {
        self.port = port
        self.moved = moved
    }

    /// [head] è la richiesta fino alla riga vuota.
    public func reply(to head: String) -> Reply {
        let lines = head.components(separatedBy: "\r\n")
        let first = (lines.first ?? "").split(separator: " ", omittingEmptySubsequences: false)
        guard first.count == 3, first[2].hasPrefix("HTTP/1.") else { return .status(400) }
        // Una pagina qualunque che punta un suo nome su 127.0.0.1 non legge
        // niente da qui.
        let host = lines.dropFirst().first { $0.lowercased().hasPrefix("host:") }
            .map { $0.dropFirst(5).trimmingCharacters(in: .whitespaces) }
        guard host == "127.0.0.1:\(port)" else { return .status(421) }
        guard first[0] == "GET" || first[0] == "HEAD" else { return .status(405) }
        let target = first[1].prefix { $0 != "?" && $0 != "#" }
        guard target.hasPrefix("/"), let decoded = String(target.dropFirst()).removingPercentEncoding else {
            return .status(400)
        }
        var path = decoded
        if path.isEmpty || path.hasSuffix("/") { path += "index.html" }
        guard ZipArchive.isSafe(path) else { return .status(404) }
        for (from, to) in moved where path.hasPrefix(from + "/") {
            path = to + path.dropFirst(from.count)
        }
        return .file(path: path, type: Self.type(of: path), bodyWanted: first[0] == "GET")
    }

    /// Le righe prima del corpo.
    public static func head(status: Int, type: String = "text/plain; charset=utf-8", length: Int = 0) -> Data {
        let words = [
            200: "OK", 400: "Bad Request", 404: "Not Found", 405: "Method Not Allowed", 413: "Content Too Large",
            421: "Misdirected Request",
        ]
        let lines = [
            "HTTP/1.1 \(status) \(words[status] ?? "Error")",
            "Content-Type: \(type)",
            "Content-Length: \(length)",
            "Cache-Control: no-cache",
            "X-Content-Type-Options: nosniff",
            "Connection: close",
        ]
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    /// WebAssembly si compila solo col suo tipo.
    static func type(of path: String) -> String {
        let dot = path.lastIndex(of: ".")
        switch dot.map({ path[path.index(after: $0)...].lowercased() }) {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json"
        case "txt", "md": return "text/plain; charset=utf-8"
        case "wasm": return "application/wasm"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "ico": return "image/x-icon"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        case "woff2": return "font/woff2"
        default: return "application/octet-stream"
        }
    }
}
