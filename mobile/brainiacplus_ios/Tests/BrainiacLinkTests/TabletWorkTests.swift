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

    func testCleansNames() {
        XCTAssertEqual(TabletProjects.cleaned("  Idee:  2027/estate \n"), "Idee 2027 estate")
        XCTAssertEqual(TabletProjects.cleaned("../.nascosto"), "nascosto")
        XCTAssertEqual(TabletProjects.cleaned("Perché no?"), "Perché no")
        XCTAssertNil(TabletProjects.cleaned("..."))
        XCTAssertNil(TabletProjects.cleaned("  "))
        XCTAssertEqual(TabletProjects.cleaned(String(repeating: "a", count: 90))?.count, 60)
    }
}
