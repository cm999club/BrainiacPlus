import Foundation
import XCTest

/// Un valore JSON qualunque, confrontabile: le fixture si confrontano come
/// dizionari, non come stringhe (l'ordine delle chiavi non conta).
enum JSONValue: Codable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let object) = self { return object[key] }
        return nil
    }

    var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var int: Int? {
        if case .number(let value) = self { return Int(value) }
        return nil
    }

    var isNull: Bool { self == .null }

    var stringArray: [String]? {
        guard case .array(let values) = self else { return nil }
        return values.compactMap(\.string)
    }

    /// Ri-serializza il valore (per dare un messaggio a un decoder).
    var jsonText: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try! encoder.encode(self), as: UTF8.self)
    }

    static func parse(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }
}

enum Fixtures {
    /// Fixture che solo il telefono Android legge: l'app iPhone non apre
    /// sessioni dati, e nessun test Swift le carica. Il motivo sta accanto.
    static let dartOnly: [String: String] = [
        "session_automations_list": "l'iPhone non apre sessioni dati: la legge solo il telefono Android",
        "session_event_busy": "l'iPhone non apre sessioni dati: lo legge solo il telefono Android",
        "v1_request": "il telefono non manda più il v1: la fixture la legge solo il test Dart che verifica il rifiuto",
    ]

    static func directory() throws -> URL {
        try XCTUnwrap(
            Bundle.module.url(forResource: "Fixtures", withExtension: nil),
            "la cartella Fixtures non è fra le risorse del test"
        )
    }

    static func load(_ name: String) throws -> JSONValue {
        let url = try directory().appendingPathComponent("\(name).json")
        return try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
    }

    /// Tutte le fixture presenti su disco, per accorgersi di una nuova non
    /// coperta.
    static func allOnDisk() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory().path)
            .filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(".json".count)) }
            .sorted()
    }

    /// Il testo di tutti gli altri file di test di questo modulo: una fixture
    /// è coperta se un test ne nomina il nome fra virgolette. È un controllo
    /// testuale, ma non passa a vuoto come l'elenco scritto a mano.
    static func swiftTestSources() throws -> String {
        let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let files = try FileManager.default.contentsOfDirectory(
            at: here, includingPropertiesForKeys: nil
        )
        return try files
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "FixtureSupport.swift" }
            .map { try String(contentsOf: $0, encoding: .utf8) }
            .joined(separator: "\n")
    }
}
