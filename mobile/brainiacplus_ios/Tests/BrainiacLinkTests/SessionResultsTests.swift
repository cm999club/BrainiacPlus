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
