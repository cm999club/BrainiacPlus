import XCTest
@testable import BrainiacLink

/// Le parole della plancia e delle pagine, e le risposte d'esempio con cui
/// la CI fotografa l'app.
final class BoardCopyTests: XCTestCase {
    private func status(_ text: String) throws -> PhoneStatusItem {
        let raw = try JSONDecoder().decode(LinkJSON.self, from: Data(text.utf8))
        return try XCTUnwrap(PhoneStatusItem.parse(raw))
    }

    func testHeadlineSaysWhoWorksAndWhatWaits() throws {
        let calm = try status(#"{"core": {"busy": false}}"#)
        XCTAssertNil(BoardCopy.headline(nil, waiting: 0))
        XCTAssertEqual(BoardCopy.headline(calm, waiting: 0), "Tutto tranquillo, niente ti aspetta")
        XCTAssertEqual(BoardCopy.headline(calm, waiting: 2), "Tutto tranquillo, 2 domande aspettano te")
        let one = try status(
            #"{"core": {"busy": true}, "agents": [{"id": "a", "status": "running", "project": "/w/forno", "steps": 3}, {"id": "b", "status": "queued"}]}"#
        )
        XCTAssertEqual(BoardCopy.headline(one, waiting: 1), "Un agente al lavoro, una domanda aspetta te")
        XCTAssertEqual(BoardCopy.said(one, waiting: 0), "Lavoro su forno")
        XCTAssertEqual(BoardCopy.said(one, waiting: 1), "Ho una domanda per te")
        XCTAssertEqual(BoardCopy.said(calm, waiting: 0), "Che cosa facciamo?")
        XCTAssertEqual(BoardCopy.agent(one.agents[0]), "Al lavoro · forno · 3 passi")
    }

    func testResumeStartsFromWhereTheComputerIs() {
        let first = PhoneProjectItem(path: "/w/a", name: "a", kind: "", description: nil)
        let second = PhoneProjectItem(path: "/w/b", name: "b", kind: "", description: nil)
        let focus = PhoneFocus(chat: PhoneChatRef(project: "/w/b", sessionId: "1"), busy: false)
        XCTAssertEqual(BoardCopy.resume([first, second], focus: focus, status: nil), second)
        XCTAssertEqual(BoardCopy.resume([first, second], focus: nil, status: nil), first)
        XCTAssertNil(BoardCopy.resume([], focus: focus, status: nil))
    }

    func testAProjectAlwaysHasACover() {
        func project(_ kind: String, _ outcome: String? = nil) -> PhoneProjectItem {
            PhoneProjectItem(path: "/w/a", name: "a", kind: kind, description: nil, outcome: outcome)
        }
        XCTAssertEqual(ProjectCover.art(project("generic", "reel")), "reel")
        XCTAssertEqual(ProjectCover.art(project("flutter")), "phone-app")
        XCTAssertEqual(ProjectCover.art(project("mai-visto", "mai-vista")), "blank")
        XCTAssertEqual(ProjectCover.label(project("go"), in: nil), "Go")
        XCTAssertNil(ProjectCover.label(project("mai-visto"), in: nil))
    }

    func testUpcomingReadsLikeAPerson() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = Date(timeIntervalSince1970: 1_798_286_400)  // 26 dicembre 2026, 12:00
        func at(_ hours: Double) -> String {
            BoardCopy.upcoming(now.addingTimeInterval(hours * 3600), now: now, calendar: calendar)
        }
        XCTAssertEqual(at(6), "oggi alle 18:00")
        XCTAssertEqual(at(20), "domani alle 08:00")
        XCTAssertEqual(at(44.5), "lun 28 dic alle 08:30")
    }

    func testFileSizes() {
        XCTAssertEqual(BoardCopy.fileSize(512), "512 byte")
        XCTAssertEqual(BoardCopy.fileSize(20_480), "20 KB")
        XCTAssertEqual(BoardCopy.fileSize(3 << 30), "3,0 GB")
    }

    func testAnAutomationNeedsEverything() {
        XCTAssertNil(AutomationCopy.params(name: " ", instruction: "x", schedule: "y"))
        XCTAssertNil(AutomationCopy.params(name: "x", instruction: "y", schedule: ""))
        XCTAssertEqual(
            AutomationCopy.params(name: " Rassegna ", instruction: "Leggi le notizie", schedule: "0 8 * * *"),
            ["name": .string("Rassegna"), "instruction": .string("Leggi le notizie"), "schedule": .string("0 8 * * *")]
        )
    }

    /// `tool/demo.json` riempie le schermate che la CI fotografa: ogni
    /// risposta si legge come se arrivasse dal computer.
    func testTheDemoAnswersAreRealAnswers() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tool/demo.json")
        let demo = try JSONDecoder().decode(LinkJSON.self, from: Data(contentsOf: url))
        func answer(_ method: String) throws -> LinkJSON { try XCTUnwrap(demo[method], method) }

        let status = try XCTUnwrap(SessionResults.status(from: answer("status.get")))
        XCTAssertFalse(status.agents.isEmpty)
        let projects = SessionResults.projects(from: try answer("projects.list"))
        XCTAssertGreaterThan(projects.count, 5)
        for project in projects { XCTAssertNotEqual(ProjectCover.art(project), "blank", project.name) }
        XCTAssertNotNil(SessionResults.overview(from: try answer("project.overview")))
        XCTAssertFalse(SessionResults.interactions(from: try answer("interactions.list")).isEmpty)
        XCTAssertFalse(SessionResults.chats(from: try answer("chats.list")).isEmpty)
        XCTAssertFalse(PhoneChatPage.parse(try answer("chat.read")).messages.isEmpty)
        XCTAssertNotNil(PhoneFocus.parse(try answer("focus.get")).chat)
        XCTAssertFalse(try XCTUnwrap(PhoneFolderListing.parse(answer("project.files"))).entries.isEmpty)
        XCTAssertNotNil(PhoneFilePreview.parse(try answer("project.file")))
        XCTAssertFalse(try XCTUnwrap(PhoneThreadList.parse(answer("threads.list"))).threads.isEmpty)
        XCTAssertNotNil(PhoneThreadItem.parse(try answer("threads.get")["thread"]))
        XCTAssertNotNil(PhoneMachineReading.parse(try answer("machine.get")))
        XCTAssertNotNil(SessionResults.figures(from: try answer("machine.get")))
        XCTAssertFalse(try XCTUnwrap(PhoneAutomationList.parse(try answer("automations.list"))).automations.isEmpty)
        XCTAssertFalse(SessionResults.skills(from: try answer("skills.list")).isEmpty)
        XCTAssertNotNil(SessionResults.skillBody(from: try answer("skills.get")))
        XCTAssertNotNil(SessionResults.identity(from: try answer("project.identity")))
        XCTAssertNotNil(PhoneBrand.parse(try answer("project.brand")).identity)
        XCTAssertNotNil(SessionResults.brandImage(from: try answer("project.brand.image")))
        XCTAssertFalse(PhoneModelsState.parse(try answer("models.get")).engines.isEmpty)
    }
}
