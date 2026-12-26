import XCTest
@testable import BrainiacLink

/// «Nuovo progetto» dall'iPhone, sulle stesse fixture che leggono i test
/// Dart: la galleria, i parametri della creazione, l'avanzamento.
final class ProjectCreationTests: XCTestCase {
    private func fixture(_ name: String) throws -> LinkJSON {
        let value = try Fixtures.load(name)
        return try JSONDecoder().decode(LinkJSON.self, from: JSONEncoder().encode(value))
    }

    private func recipes() throws -> LinkJSON { try fixture("session_project_recipes") }

    private func gallery(canRun: Bool = false) throws -> PhoneProjectGallery {
        guard case .object(var result)? = try recipes()["message"]?["result"] else {
            throw XCTSkip("fixture senza risultato")
        }
        result["canRunAgent"] = .bool(canRun)
        return try XCTUnwrap(PhoneProjectGallery.parse(.object(result)))
    }

    func testGalleryParsesAsTheFixtureSays() throws {
        let expect = try XCTUnwrap(recipes()["expect"])
        func ids(_ key: String) -> [String]? { expect[key]?.array?.compactMap(\.string) }
        let gallery = try gallery()

        XCTAssertEqual(gallery.shelves.map(\.id), ids("groups"))
        XCTAssertEqual(gallery.outcomes.map(\.id), ids("outcomes"))
        XCTAssertEqual(gallery.outcomes.filter(gallery.isLocked).map(\.id), ids("locked"))
        XCTAssertTrue(try self.gallery(canRun: true).outcomes.allSatisfy { !(try! self.gallery(canRun: true)).isLocked($0) })

        let reel = try XCTUnwrap(gallery.outcome("reel"))
        XCTAssertEqual(reel.label, "Reel o storia")
        XCTAssertEqual(reel.choices.map(\.id), ["format", "length", "tone"])
        XCTAssertEqual(reel.choices[1].start, "30s")
        XCTAssertTrue(reel.files)
        XCTAssertFalse(reel.requests.isEmpty)
        XCTAssertNil(gallery.outcome(nil))
    }

    func testAnOldComputerHasNoGallery() {
        XCTAssertNil(PhoneProjectGallery.parse(.object(["recipes": .array([])])))
    }

    /// Quello che non si legge si salta, senza perdere il resto.
    func testBrokenEntriesAreSkipped() throws {
        let raw: LinkJSON = .object([
            "groups": .array([.object(["id": .string("video")]), .object(["id": .string("docs")])]),
            "outcomes": .array([
                .object(["label": .string("senza id")]),
                .object([
                    "id": .string("nuovo"), "group": .string("video"),
                    "choices": .array([
                        .object(["id": .string("vuota"), "options": .array([])]),
                        .object([
                            "id": .string("format"), "start": .string("mai visto"),
                            "options": .array([.object(["id": .string("1x1")])]),
                        ]),
                    ]),
                ]),
            ]),
        ])
        let gallery = try XCTUnwrap(PhoneProjectGallery.parse(raw))
        XCTAssertEqual(gallery.shelves.map(\.id), ["video"])
        let new = try XCTUnwrap(gallery.outcome("nuovo"))
        XCTAssertEqual(new.label, "nuovo")
        XCTAssertEqual(new.symbol, "sparkles")
        XCTAssertEqual(new.choices.map(\.id), ["format"])
        XCTAssertEqual(new.choices[0].start, "1x1")
    }

    func testWordsFindTheRightCard() throws {
        let gallery = try gallery()
        func first(_ text: String) -> String? { gallery.matching(text).first?.id }

        XCTAssertEqual(first("Un reel su come faccio il pane"), "reel")
        XCTAssertEqual(first("un logo per la mia app"), "logo")
        XCTAssertEqual(first("pubblicita"), "spot")
        XCTAssertEqual(first("Bot Telegram per le ordinazioni"), "telegram-bot")
        XCTAssertEqual(first("un sito, poi un reel"), "site")
        // La parola che si sta ancora scrivendo, anche a metà etichetta.
        XCTAssertEqual(first("volan"), "poster")
        XCTAssertTrue(gallery.matching("").isEmpty)
        XCTAssertTrue(gallery.matching("  ,;").isEmpty)
        XCTAssertTrue(gallery.matching("xyzzy").isEmpty)
    }

    func testIdeaSendsWhatTheFixtureSends() throws {
        let file = try fixture("session_project_creation")
        var idea = PhoneProjectIdea(try XCTUnwrap(gallery().outcome("reel")))
        idea.about = "  come faccio il pane in casa\n"
        idea.picked["length"] = "60s"
        XCTAssertEqual(LinkJSON.object(idea.params), file["create"])

        let id = try XCTUnwrap(PhoneProjectCreation.id(in: XCTUnwrap(file["begun"])))
        XCTAssertEqual(LinkJSON.object(PhoneProjectCreation.follow(id)), file["follow"])
    }

    func testANameOfThePersonAndTheStart() throws {
        let gallery = try gallery(canRun: true)
        var idea = PhoneProjectIdea(try XCTUnwrap(gallery.outcome("phone-app")))
        XCTAssertEqual(idea.params["start"], .bool(false), "senza una descrizione non c'è da costruire")
        idea.about = "Un'app per la spesa"
        idea.name = " Spesa "
        XCTAssertEqual(idea.params["start"], .bool(true))
        XCTAssertEqual(idea.params["name"], .string("Spesa"))
        XCTAssertEqual(idea.params["autoName"], .bool(false))
        idea.start = false
        XCTAssertEqual(idea.params["start"], .bool(false))
        // Un progetto di file non ha niente da costruire.
        XCTAssertNil(PhoneProjectIdea(try XCTUnwrap(gallery.outcome("logo"))).params["start"])
    }

    /// Il computer conta in unità UTF-16 e rifiuta un nome più lungo.
    func testLongTextStopsWhereTheComputerCounts() throws {
        var idea = PhoneProjectIdea(try XCTUnwrap(gallery().outcome("logo")))
        idea.name = String(repeating: "🥖", count: 100)
        idea.about = String(repeating: "a", count: 5000)
        XCTAssertEqual(idea.params["name"]?.string?.utf16.count, PhoneProjectIdea.nameLimit)
        XCTAssertEqual(idea.params["description"]?.string?.count, PhoneProjectIdea.aboutLimit)
    }

    func testEveryAnswerOfTheComputer() throws {
        let answers = try XCTUnwrap(fixture("session_project_creation")["answers"])
        func read(_ name: String) throws -> PhoneProjectCreation {
            PhoneProjectCreation.parse(try XCTUnwrap(answers[name]))
        }
        XCTAssertEqual(try read("running"), .running(progress: 0.25, step: "Preparo la cartella", waiting: false))
        XCTAssertEqual(try read("starting"), .begun)
        XCTAssertEqual(
            try read("done"),
            .done(PhoneMadeProject(path: "/work/come-faccio-il-pane", name: "come-faccio-il-pane", agentStarted: false))
        )
        XCTAssertEqual(try read("failed"), .failed("Manca flutter."))
        XCTAssertEqual(try read("unknown"), .failed(nil))
        XCTAssertEqual(PhoneProjectCreation.parse(.object(["phase": .string("done")])), .failed(nil))
    }

    func testTheLineUnderAProjectName() throws {
        let gallery = try gallery()
        let raw: LinkJSON = .object([
            "path": .string("/work/pane"), "outcome": .string("reel"), "description": .string("Il pane."),
        ])
        let project = try XCTUnwrap(PhoneProjectItem.parse(raw))
        XCTAssertEqual(CreationCopy.line(project, in: gallery), "Reel o storia · Il pane.")
        XCTAssertEqual(CreationCopy.line(project, in: nil), "Il pane.")
        let bare = try XCTUnwrap(PhoneProjectItem.parse(.object(["path": .string("/work/x")])))
        XCTAssertNil(CreationCopy.line(bare, in: gallery))
    }
}
