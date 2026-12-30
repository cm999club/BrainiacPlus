import Foundation
import XCTest

@testable import BrainiacLink

final class CraftWebTests: XCTestCase {
    // MARK: - L'elenco

    func testEveryAppIsPinned() throws {
        XCTAssertEqual(Set(CraftWebApp.all.map(\.id)).count, CraftWebApp.all.count)
        let hex = CharacterSet(charactersIn: "0123456789abcdef")
        for app in CraftWebApp.all {
            XCTAssertEqual(app.archive.scheme, "https")
            XCTAssertEqual(app.archive.host, "github.com")
            XCTAssertTrue(app.archive.path.contains("/v\(app.version)/"), app.id)
            XCTAssertEqual(app.sha256.count, 64)
            XCTAssertTrue(CharacterSet(charactersIn: app.sha256).isSubset(of: hex))
            XCTAssertGreaterThan(app.bytes, 0)
            XCTAssertFalse(app.id.contains("/"))
            XCTAssertFalse(app.licence.isEmpty)
        }
        let photo = try XCTUnwrap(CraftWebApp.all.first)
        XCTAssertEqual(CraftCopy.about(photo), "Versione 0.24.6 · 33 MB · Licenza MIT o Apache 2.0")
    }

    // MARK: - L'archivio

    /// Una cartella, una pagina com'è e uno script compresso, con un
    /// commento in fondo.
    private let sample = Data(
        base64Encoded:
            "UEsDBBQAAAAAAAAAIVwAAAAAAAAAAAAAAAAFAAAAc2l0ZS9QSwMEFAAAAAAAAAAhXHtGf6YLAAAACwAAAA8AAABzaXRlL2luZGV4Lmh0bWw8cD5jaWFvPC9wPlBLAwQUAAAACAAAACFcpmvLfgYAAADIAAAADQAAAHNpdGUvYXBwL2EuanOrqBgeAABQSwECFAMUAAAAAAAAACFcAAAAAAAAAAAAAAAABQAAAAAAAAAAAAAAgAEAAAAAc2l0ZS9QSwECFAMUAAAAAAAAACFce0Z/pgsAAAALAAAADwAAAAAAAAAAAAAAgAEjAAAAc2l0ZS9pbmRleC5odG1sUEsBAhQDFAAAAAgAAAAhXKZry34GAAAAyAAAAA0AAAAAAAAAAAAAAIABWwAAAHNpdGUvYXBwL2EuanNQSwUGAAAAAAMAAwCrAAAAjAAAAAUAZmF0dG8="
    )!

    func testReadsTheArchive() throws {
        let archive = try ZipArchive(sample)
        XCTAssertEqual(archive.entries.map(\.path), ["site/", "site/index.html", "site/app/a.js"])
        XCTAssertEqual(archive.entries.map(\.isFolder), [true, false, false])
        XCTAssertEqual(archive.entries.map(\.method), [0, 0, 8])
        XCTAssertEqual(archive.entries.map(\.size), [0, 11, 200])
        XCTAssertEqual(try archive.packed(archive.entries[1]), Data("<p>ciao</p>".utf8))
        XCTAssertEqual(try archive.packed(archive.entries[2]).count, archive.entries[2].packed)
        XCTAssertLessThan(archive.entries[2].packed, 200)
    }

    func testRefusesWhatIsNotAnArchive() {
        XCTAssertThrowsError(try ZipArchive(Data())) { XCTAssertEqual($0 as? ZipArchive.Failure, .notAnArchive) }
        XCTAssertThrowsError(try ZipArchive(Data(repeating: 7, count: 500)))
        // Tagliato a metà: l'elenco in fondo non c'è più.
        XCTAssertThrowsError(try ZipArchive(sample.prefix(sample.count / 2)))
        // Tagliato davanti: gli indirizzi dell'elenco puntano fuori posto.
        XCTAssertThrowsError(try ZipArchive(sample.dropFirst(40)))
    }

    func testNoFileLeavesItsFolder() throws {
        var evil = sample
        while let range = evil.range(of: Data("site/index.html".utf8)) {
            evil.replaceSubrange(range, with: Data("site/../../a.sh".utf8))
        }
        XCTAssertThrowsError(try ZipArchive(evil)) {
            XCTAssertEqual($0 as? ZipArchive.Failure, .unsafePath("site/../../a.sh"))
        }
        for path in ["", "/etc/hosts", "a/../b", "..", "./a", "a\\b", "a\0b"] {
            XCTAssertFalse(ZipArchive.isSafe(path), path)
        }
        XCTAssertTrue(ZipArchive.isSafe("app/photocraft..part-aa"))
    }

    // MARK: - Il sito

    private let site = LocalSite(port: 9470, moved: ["app/snippets": "snippets"])

    private func ask(_ line: String, host: String? = "127.0.0.1:9470") -> LocalSite.Reply {
        site.reply(to: ([line] + (host.map { ["Host: \($0)"] } ?? []) + ["Accept: */*"]).joined(separator: "\r\n"))
    }

    func testServesFiles() {
        XCTAssertEqual(
            ask("GET / HTTP/1.1"), .file(path: "index.html", type: "text/html; charset=utf-8", bodyWanted: true))
        XCTAssertEqual(
            ask("GET /app/x.wasm?v=2 HTTP/1.1"), .file(path: "app/x.wasm", type: "application/wasm", bodyWanted: true))
        XCTAssertEqual(
            ask("HEAD /a%20b.part-aa HTTP/1.1"),
            .file(path: "a b.part-aa", type: "application/octet-stream", bodyWanted: false))
    }

    func testFindsAFolderThatMoved() {
        XCTAssertEqual(
            ask("GET /app/snippets/e/inline0.js HTTP/1.1"),
            .file(path: "snippets/e/inline0.js", type: "text/javascript; charset=utf-8", bodyWanted: true))
        XCTAssertEqual(
            ask("GET /app/snippetsx.js HTTP/1.1"),
            .file(path: "app/snippetsx.js", type: "text/javascript; charset=utf-8", bodyWanted: true))
    }

    func testRefusesTheRest() {
        XCTAssertEqual(ask("GET /../secret HTTP/1.1"), .status(404))
        XCTAssertEqual(ask("GET /%2e%2e/secret HTTP/1.1"), .status(404))
        XCTAssertEqual(ask("GET //etc/hosts HTTP/1.1"), .status(404))
        XCTAssertEqual(ask("POST / HTTP/1.1"), .status(405))
        XCTAssertEqual(ask("GET / HTTP/1.1", host: "evil.example:9470"), .status(421))
        XCTAssertEqual(ask("GET / HTTP/1.1", host: nil), .status(421))
        XCTAssertEqual(ask("ciao"), .status(400))
        XCTAssertEqual(ask(""), .status(400))
    }

    func testAnswerHead() {
        let head = String(decoding: LocalSite.head(status: 200, type: "application/wasm", length: 12), as: UTF8.self)
        XCTAssertTrue(head.hasPrefix("HTTP/1.1 200 OK\r\nContent-Type: application/wasm\r\nContent-Length: 12\r\n"))
        XCTAssertTrue(head.hasSuffix("\r\nConnection: close\r\n\r\n"))
    }
}
