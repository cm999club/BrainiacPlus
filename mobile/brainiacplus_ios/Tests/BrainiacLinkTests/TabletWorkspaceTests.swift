import Foundation
import XCTest

@testable import BrainiacLink

final class TabletWorkspaceTests: XCTestCase {
    private var home: URL!
    private var space: TabletWorkspace!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("progetto"), withIntermediateDirectories: true)
        space = TabletWorkspace(root: home.appendingPathComponent("progetto"))
        try space.write("brief.md", "# Pane\n\nUn reel sul pane fatto in casa\n")
        try space.write("testi/gancio.md", "Il pane di casa\nin tre secondi")
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: home) }

    func testListsFilesAndFolders() throws {
        try space.write("foto 10.txt", "a")
        try space.write("foto 9.txt", "a")
        XCTAssertEqual(try space.list().map(\.path), ["brief.md", "foto 9.txt", "foto 10.txt", "testi"])
        XCTAssertEqual(try space.list("testi"), [.init(path: "testi/gancio.md", isFolder: false, bytes: 30)])
        XCTAssertThrowsError(try space.list("niente")) {
            XCTAssertEqual($0 as? TabletWorkspace.Failure, .missing("niente"))
        }
    }

    func testReadsAPieceAtATime() throws {
        try space.write("lungo.txt", (1...450).map(String.init).joined(separator: "\n"))
        let first = try space.read("lungo.txt")
        XCTAssertEqual(first.total, 450)
        XCTAssertTrue(first.text.hasPrefix("1\n2\n"))
        XCTAssertTrue(first.text.hasSuffix("\n200"))
        let last = try space.read("lungo.txt", from: 401)
        XCTAssertTrue(last.text.hasPrefix("401\n") && last.text.hasSuffix("\n450"))
        XCTAssertEqual(try space.read("lungo.txt", from: 9999).first, 450)
    }

    func testSearchesEveryFolder() throws {
        XCTAssertEqual(
            try space.search("PANE"),
            [
                .init(path: "brief.md", line: 1, text: "# Pane"),
                .init(path: "brief.md", line: 3, text: "Un reel sul pane fatto in casa"),
                .init(path: "testi/gancio.md", line: 1, text: "Il pane di casa"),
            ])
        XCTAssertEqual(try space.search("pane", in: "testi").count, 1)
        XCTAssertEqual(try space.search(""), [])
        try space.write("tanti.txt", Array(repeating: "pane", count: 100).joined(separator: "\n"))
        XCTAssertEqual(try space.search("pane").count, TabletWorkspace.hits)
    }

    func testChangesOnlyWhatIsThereOnce() throws {
        try space.replace("brief.md", "fatto in casa", with: "della nonna")
        XCTAssertTrue(try space.read("brief.md").text.contains("sul pane della nonna"))
        XCTAssertThrowsError(try space.replace("brief.md", "a", with: "b"))
        XCTAssertThrowsError(try space.replace("brief.md", "pizza", with: "b")) {
            XCTAssertEqual($0 as? TabletWorkspace.Failure, .notOnce("brief.md", found: 0))
        }
        XCTAssertThrowsError(try space.replace("brief.md", "", with: "b"))
    }

    func testMovesWithoutCovering() throws {
        try space.move("brief.md", to: "vecchi/brief.md")
        XCTAssertEqual(try space.list("vecchi").map(\.path), ["vecchi/brief.md"])
        XCTAssertThrowsError(try space.move("vecchi/brief.md", to: "testi/gancio.md")) {
            XCTAssertEqual($0 as? TabletWorkspace.Failure, .taken("testi/gancio.md"))
        }
        XCTAssertThrowsError(try space.move("brief.md", to: "x.md"))
    }

    func testNothingLeavesTheProject() throws {
        let secret = home.appendingPathComponent("segreto.txt")
        try Data("segreto".utf8).write(to: secret)
        for path in ["../segreto.txt", "testi/../../segreto.txt", secret.path, "~/x", ".git/config", "testi/.env"] {
            XCTAssertThrowsError(try space.read(path), path) {
                XCTAssertEqual($0 as? TabletWorkspace.Failure, .outside(path))
            }
            XCTAssertThrowsError(try space.write(path, "x"), path)
        }
        XCTAssertThrowsError(try space.write("", "x"))
        // Un collegamento verso fuori, a un file e a una cartella.
        let files = FileManager.default
        try files.createSymbolicLink(at: space.root.appendingPathComponent("link.txt"), withDestinationURL: secret)
        try files.createSymbolicLink(at: space.root.appendingPathComponent("fuori"), withDestinationURL: home)
        XCTAssertThrowsError(try space.read("link.txt"))
        XCTAssertThrowsError(try space.write("link.txt", "x"))
        XCTAssertThrowsError(try space.write("fuori/nuovo.txt", "x"))
        XCTAssertFalse(try space.list().contains { $0.path == "link.txt" || $0.path == "fuori" })
        XCTAssertEqual(try String(contentsOf: secret, encoding: .utf8), "segreto")
    }

    func testReadsOnlyText() throws {
        try Data([0x89, 0x50, 0, 1]).write(to: space.root.appendingPathComponent("foto.png"))
        XCTAssertThrowsError(try space.read("foto.png")) {
            XCTAssertEqual($0 as? TabletWorkspace.Failure, .notText("foto.png"))
        }
        XCTAssertEqual(try space.search("P"), try space.search("p"))
    }
}
