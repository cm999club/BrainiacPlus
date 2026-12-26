import Foundation
import XCTest

@testable import BrainiacLink

final class TabletCommandTests: XCTestCase {
    private func command(_ text: String) throws -> TabletCommand? {
        let call = try JSONDecoder().decode(LinkJSON.self, from: Data(text.utf8))
        return TabletCommand(name: call["name"]?.string ?? "", arguments: call["arguments"] ?? .object([:]))
    }

    func testReadsACall() throws {
        XCTAssertEqual(try command(#"{"name": "list_files", "arguments": {}}"#), .list(folder: ""))
        XCTAssertEqual(
            try command(#"{"name": "read_file", "arguments": {"path": "a.md", "from_line": 201}}"#),
            .read(path: "a.md", from: 201))
        XCTAssertEqual(
            try command(#"{"name": "read_file", "arguments": {"path": "a.md", "from_line": -3}}"#),
            .read(path: "a.md", from: 1))
        XCTAssertEqual(
            try command(#"{"name": "replace_text", "arguments": {"path": "a", "old": "b", "new": ""}}"#),
            .replace(path: "a", old: "b", new: ""))
        XCTAssertNil(try command(#"{"name": "write_file", "arguments": {"path": "a.md"}}"#))
        XCTAssertNil(try command(#"{"name": "rm", "arguments": {"path": "a.md"}}"#))
        XCTAssertTrue(TabletCommand.misread("rm").text.contains("non esiste"))
        XCTAssertTrue(TabletCommand.misread("write_file").text.contains("manca"))
    }

    func testRunsInTheProject() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let space = TabletWorkspace(root: home)
        XCTAssertEqual(TabletCommand.list(folder: "").run(in: space), .init(text: "La cartella è vuota.", ok: true))
        XCTAssertTrue(TabletCommand.write(path: "testi/a.md", text: "ciao").run(in: space).ok)
        XCTAssertEqual(TabletCommand.list(folder: "").run(in: space).text, "testi/")
        XCTAssertEqual(TabletCommand.read(path: "testi/a.md", from: 1).run(in: space).text, "ciao")
        XCTAssertEqual(TabletCommand.search(text: "CIA", folder: "").run(in: space).text, "testi/a.md:1: ciao")
        XCTAssertTrue(TabletCommand.replace(path: "testi/a.md", old: "ciao", new: "eccomi").run(in: space).ok)
        XCTAssertTrue(TabletCommand.move(path: "testi/a.md", to: "b.md").run(in: space).ok)
        XCTAssertEqual(TabletCommand.read(path: "b.md", from: 1).run(in: space).text, "eccomi")
        let outside = TabletCommand.read(path: "../x", from: 1).run(in: space)
        XCTAssertEqual(outside, .init(text: "«../x» è fuori dal progetto.", ok: false))
        XCTAssertTrue(
            TabletCommand.write(path: "l.txt", text: (1...201).map(String.init).joined(separator: "\n"))
                .run(in: space).ok)
        XCTAssertTrue(
            TabletCommand.read(path: "l.txt", from: 1).run(in: space).text.hasPrefix("[righe 1-200 di 201]\n1\n"))
    }

    func testTheModelReadsValidTools() throws {
        for signature in TabletCommand.signatures {
            let tool = try JSONDecoder().decode(LinkJSON.self, from: Data(signature.utf8))
            let name = try XCTUnwrap(tool["function"]?["name"]?.string)
            XCTAssertTrue(TabletCommand.misread(name).text.contains("manca"), name)
        }
        XCTAssertTrue(TabletCommand.prompt.hasPrefix("# Tools\n\nYou may call"))
        // Le istruzioni non devono mangiarsi la conversazione.
        XCTAssertLessThan(TabletCommand.prompt.count, 2_400)
        XCTAssertEqual(
            TabletCommand.reply([.init(text: "a", ok: true), .init(text: "b", ok: false)]),
            "<tool_response>\na\n</tool_response>\n<tool_response>\nb\n</tool_response>")
    }
}
