import Foundation
import XCTest

@testable import BrainiacLink

final class TabletWorkTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: home) }

    /// Un modello che dice, giro per giro, quello che gli si è scritto.
    private func work(_ rounds: [[TabletReply]]) async throws -> (asked: [String], events: [TabletWork.Event]) {
        var asked: [String] = []
        var events: [TabletWork.Event] = []
        try await TabletWork.run("Scrivi una nota", in: TabletWorkspace(root: home)) { message in
            let pieces = rounds[min(asked.count, rounds.count - 1)]
            asked.append(message)
            return AsyncThrowingStream { out in
                for piece in pieces { out.yield(piece) }
                out.finish()
            }
        } tell: { events.append($0) }
        return (asked, events)
    }

    private func write(_ path: String) -> TabletReply {
        .call(name: "write_file", arguments: .object(["path": .string(path), "text": .string("ciao")]))
    }

    func testGoesOnUntilTheModelIsDone() async throws {
        let done = try await work([[.text("Subito."), write("nota.md")], [.text("Fatto."), .speed(18)]])
        XCTAssertEqual(
            done.events,
            [.text("Subito."), .step(label: "Scrivo nota.md", changes: true, ok: true), .text("Fatto."), .speed(18)])
        XCTAssertEqual(
            done.asked, ["Scrivi una nota", "<tool_response>\nScritto nota.md.\n</tool_response>"])
        XCTAssertEqual(try String(contentsOf: home.appendingPathComponent("nota.md"), encoding: .utf8), "ciao")
    }

    func testTheModelReadsItsMistakes() async throws {
        let done = try await work([[.call(name: "rm", arguments: .object([:])), write("../fuori.md")], [.text("Ah.")]])
        XCTAssertEqual(done.events, [.step(label: "Scrivo ../fuori.md", changes: true, ok: false), .text("Ah.")])
        XCTAssertTrue(done.asked[1].contains("non esiste"))
        XCTAssertTrue(done.asked[1].contains("fuori dal progetto"))
    }

    func testStopsAModelThatGoesInCircles() async throws {
        let done = try await work([[.call(name: "list_files", arguments: .object([:]))]])
        XCTAssertEqual(done.asked.count, TabletWork.rounds)
        XCTAssertEqual(done.events.last, .tooLong)
    }

    func testAfterStopNothingIsWritten() async throws {
        let home = home!
        let call = write("nota.md")
        let work = Task {
            try await TabletWork.run("x", in: TabletWorkspace(root: home)) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return AsyncThrowingStream { out in
                    out.yield(call)
                    out.finish()
                }
            } tell: { _ in }
        }
        _ = await work.result
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("nota.md").path))
    }

    func testKeepsProjectsAsFolders() throws {
        let projects = TabletProjects(home: home)
        XCTAssertEqual(projects.all(), [])
        let trip = try projects.create("Viaggio a Lisbona", about: " Tre giorni ")
        XCTAssertEqual(try trip.space.read("brief.md").text, "# Viaggio a Lisbona\n\nTre giorni\n")
        XCTAssertEqual(projects.all().map(\.name), ["Viaggio a Lisbona"])
        XCTAssertThrowsError(try projects.create("viaggio a lisbona")) {
            XCTAssertEqual($0 as? TabletProjects.Failure, .taken("Viaggio a Lisbona"))
        }
        let renamed = try projects.rename(trip, to: "Lisbona")
        XCTAssertEqual(try renamed.space.list().map(\.path), ["brief.md"])
        try projects.delete(renamed)
        XCTAssertEqual(projects.all(), [])
    }

    func testKeepsTheVersionBefore() throws {
        let space = TabletWorkspace(root: home)
        try space.write("testi/a.md", "prima")
        XCTAssertFalse(space.before("testi/a.md"))
        XCTAssertThrowsError(try space.putBack("testi/a.md"))
        try space.write("testi/a.md", "dopo")
        XCTAssertTrue(space.before("testi/a.md"))
        try space.putBack("testi/a.md")
        XCTAssertEqual(try space.contents("testi/a.md"), "prima")
        try space.putBack("testi/a.md")
        XCTAssertEqual(try space.contents("testi/a.md"), "dopo")
        XCTAssertEqual(try space.list().map(\.path), ["testi"])
    }

    func testBringsFilesIn() throws {
        let space = TabletWorkspace(root: home)
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }
        let name = outside.lastPathComponent
        XCTAssertEqual(try space.bring(outside), name)
        XCTAssertEqual(try space.bring(outside), name.replacingOccurrences(of: ".txt", with: " 2.txt"))
        XCTAssertEqual(try space.file(name).lastPathComponent, name)
        XCTAssertThrowsError(try space.file("../\(name)"))
    }

    func testALongFileIsReadInParts() throws {
        let space = TabletWorkspace(root: home)
        let line = String(repeating: "a", count: 999)
        try space.write("l.txt", Array(repeating: line, count: 9).joined(separator: "\n"))
        let part = try space.read("l.txt")
        XCTAssertEqual(part.text.components(separatedBy: "\n").count, 5)
        XCTAssertEqual(part.total, 9)
        try space.write("l.txt", String(repeating: "a", count: 9_000))
        XCTAssertEqual(try space.read("l.txt").text.count, TabletWorkspace.letters + 1)
        XCTAssertLessThan(TabletCopy.instructions(project: "Viaggio").count, 3_500)
    }

    func testAScriptChangesOnlyWhatItMay() throws {
        let space = TabletWorkspace(root: home)
        try space.write("a.md", "uno")
        try space.write("note/b.md", "due")
        let given = try space.texts(limit: 100)
        XCTAssertEqual(given, ["a.md": "uno", "note/b.md": "due"])
        XCTAssertEqual(try space.texts(limit: 3).count, 1)

        func apply(_ files: [String: String]?, ok: Bool = true, _ output: String = "") -> TabletCommand.Outcome {
            TabletScript.apply(.init(ok: ok, output: output, files: files), to: space, given: given)
        }
        let done = apply(["a.md": "uno", "note/b.md": "DUE", "c.md": "tre"], "3 file")
        XCTAssertEqual(done, .init(text: "3 file\nScritti: c.md, note/b.md.", ok: true))
        XCTAssertEqual(try space.contents("note/b.md"), "DUE")
        // Un percorso che non può: non si scrive nemmeno il resto.
        XCTAssertFalse(apply(["a.md": "perso", "../x": "no"]).ok)
        XCTAssertEqual(try space.contents("a.md"), "uno")
        XCTAssertEqual(apply(nil, ok: false, "ReferenceError: x"), .init(text: "ReferenceError: x", ok: false))
        XCTAssertEqual(apply(given).text, "Fatto, senza niente da mostrare.")
    }

    func testRunsAScriptWhenTheModelAsks() async throws {
        var ran: [String] = []
        var asked: [String] = []
        try await TabletWork.run("conta", in: TabletWorkspace(root: home), script: { code in
            ran.append(code)
            return .init(text: "42", ok: true)
        }) { message in
            asked.append(message)
            let first = asked.count == 1
            return AsyncThrowingStream { out in
                if first { out.yield(.call(name: "run_script", arguments: .object(["code": .string("return 42")]))) }
                out.finish()
            }
        } tell: { _ in }
        XCTAssertEqual(ran, ["return 42"])
        XCTAssertEqual(asked.last, "<tool_response>\n42\n</tool_response>")
    }

    func testCleansNames() {
        XCTAssertEqual(TabletProjects.cleaned("  Idee:  2027/estate \n"), "Idee 2027 estate")
        XCTAssertEqual(TabletProjects.cleaned("../.nascosto"), "nascosto")
        XCTAssertEqual(TabletProjects.cleaned("Perché no?"), "Perché no")
        XCTAssertNil(TabletProjects.cleaned("..."))
        XCTAssertNil(TabletProjects.cleaned("  "))
        XCTAssertEqual(TabletProjects.cleaned(String(repeating: "a", count: 90))?.count, 60)
    }
}
