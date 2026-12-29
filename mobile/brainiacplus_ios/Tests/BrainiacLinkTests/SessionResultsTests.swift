import XCTest
@testable import BrainiacLink

/// I risultati di projects.list e chats.list letti come l'elenco del telefono,
/// sulle stesse fixture che leggono i test Dart.
final class SessionResultsTests: XCTestCase {
    /// Il JSON delle fixture (JSONValue, per i test) come LinkJSON del codice.
    private func fixture(_ name: String) throws -> LinkJSON {
        let value = try Fixtures.load(name)
        return try JSONDecoder().decode(LinkJSON.self, from: JSONEncoder().encode(value))
    }

    func testProjectsFixtureParsesAsTheFixtureSays() throws {
        let file = try fixture("session_projects_list")
        let result = try XCTUnwrap(file["message"]?["result"])
        let expected = try XCTUnwrap(file["expect"]?["projects"]?.array)

        let projects = SessionResults.projects(from: result)
        XCTAssertEqual(projects.count, expected.count)
        for (project, want) in zip(projects, expected) {
            XCTAssertEqual(project.path, want["path"]?.string)
            XCTAssertEqual(project.name, want["name"]?.string)
            XCTAssertEqual(project.kind, want["kind"]?.string)
            XCTAssertEqual(project.description, want["description"]?.string)
        }
    }

    func testChatsFixtureParsesAsTheFixtureSays() throws {
        let file = try fixture("session_chats_list")
        let result = try XCTUnwrap(file["message"]?["result"])
        let expected = try XCTUnwrap(file["expect"]?["chats"]?.array)

        let chats = SessionResults.chats(from: result)
        XCTAssertEqual(chats.count, expected.count)
        for (chat, want) in zip(chats, expected) {
            XCTAssertEqual(chat.id, want["id"]?.string)
            XCTAssertEqual(chat.title, want["title"]?.string)
            if let text = want["updatedAt"]?.string {
                let formatter = ISO8601DateFormatter()
                formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                XCTAssertEqual(chat.updatedAt, formatter.date(from: text))
            } else {
                XCTAssertNil(chat.updatedAt)
            }
        }
    }

    func testProjectWithoutPathIsDropped() {
        XCTAssertNil(PhoneProjectItem.parse(.object(["name": .string("x")])))
    }

    func testChatWithoutIdIsDropped() {
        XCTAssertNil(PhoneChatItem.parse(.object(["title": .string("x")])))
    }

    func testChatTitleDefaultsToChat() {
        let chat = PhoneChatItem.parse(.object(["id": .string("a")]))
        XCTAssertEqual(chat?.title, "Chat")
    }
}

extension SessionResultsTests {
    /// Le fixture dei metodi nuovi: il parser Swift non c'è ancora, quindi qui
    /// si controlla solo che il file sia del formato atteso (messaggio con
    /// risultato, e il blocco expect). Il parsing vero arriva con il parser.
    func testNewMethodFixturesHaveTheExpectedShape() throws {
        for name in [
            "session_skills_list", "session_skills_get",
            "session_interactions_list", "session_project_identity",
        ] {
            let file = try fixture(name)
            XCTAssertNotNil(file["message"]?["result"], "\(name): manca message.result")
            XCTAssertNotNil(file["expect"], "\(name): manca expect")
        }
    }

    func testMachineFixtureParsesAsTheFixtureSays() throws {
        let file = try fixture("session_machine_get")
        let result = try XCTUnwrap(file["message"]?["result"])
        let expected = try XCTUnwrap(file["expect"])

        let reading = try XCTUnwrap(PhoneMachineReading.parse(result))
        XCTAssertEqual(reading.part, expected["part"]?.string)
        XCTAssertEqual(reading.title, expected["title"]?.string)
        let want = try XCTUnwrap(expected["sections"]?.array)
        XCTAssertEqual(reading.sections.count, want.count)
        for (section, wantSection) in zip(reading.sections, want) {
            XCTAssertEqual(section.title, wantSection["title"]?.string)
            XCTAssertEqual(section.lines, (wantSection["lines"]?.array ?? []).compactMap { $0.string })
        }
    }

    func testMachineWithoutPartIsNil() {
        XCTAssertNil(PhoneMachineReading.parse(.object(["title": .string("x")])))
    }
}

final class ComputerReadsTests: XCTestCase {
    private func fixture(_ name: String) throws -> LinkJSON {
        let value = try Fixtures.load(name)
        return try JSONDecoder().decode(LinkJSON.self, from: JSONEncoder().encode(value))
    }

    func testLinkInfoKnowsAbsentFromOff() throws {
        XCTAssertEqual(LinkInfo.parse(.object([:])), .unknown)
        XCTAssertEqual(LinkInfo.parse(.object(["relay": .null])), .relay(nil))
        let on = LinkInfo.parse(.object(["relay": .object([
            "base": .string("https://relay.example.workers.dev"),
            "room": .string("Q2l0dGFkaW5hbnphMTIzNA"),
        ])]))
        XCTAssertEqual(on, .relay(RelayEndpoint(base: "https://relay.example.workers.dev", room: "Q2l0dGFkaW5hbnphMTIzNA")))
    }

    func testAnswerParamsAndCompleteness() throws {
        let file = try fixture("session_interactions_list")
        let result = try XCTUnwrap(file["message"]?["result"])
        let items = SessionResults.interactions(from: result)
        let question = try XCTUnwrap(items.first { !$0.isApproval })
        let approval = try XCTUnwrap(items.first { $0.isApproval })
        let text = try XCTUnwrap(question.questions.first?.question)
        XCTAssertFalse(InteractionAnswerParams.isComplete(question, picks: [:]))
        XCTAssertFalse(InteractionAnswerParams.isComplete(question, picks: [text: ["Verde"]]))
        XCTAssertTrue(InteractionAnswerParams.isComplete(question, picks: [text: ["Blu"]]))
        XCTAssertFalse(InteractionAnswerParams.isComplete(approval, picks: [:]))
        let params = InteractionAnswerParams.make(id: question.id, picks: [text: ["Blu"]])
        XCTAssertEqual(params["id"], .string(question.id))
        XCTAssertEqual(params["choices"]?[text], .array([.string("Blu")]))
    }

    func testComputerCopy() throws {
        let file = try fixture("session_status")
        let status = try XCTUnwrap(SessionResults.status(from: XCTUnwrap(file["message"]?["result"])))
        XCTAssertEqual(ComputerCopy.core(status), "Il Core sta lavorando su rete7.")
        XCTAssertEqual(ComputerCopy.engine(status.engine), "qwen3.8-27b · 67 token/s · sta rispondendo")
        XCTAssertEqual(ComputerCopy.machine(status), "CPU 42 % · memoria 67 % · disco 55 %")
        XCTAssertEqual(ComputerCopy.agentStatus("running"), "al lavoro")
        XCTAssertNil(ComputerCopy.engine(nil))
        XCTAssertEqual(
            status.internet.map(ComputerCopy.internet),
            "Computer · Collegato alla rete, ma internet non risponde")
        XCTAssertNil(ComputerCopy.projectName(nil))
    }
}
