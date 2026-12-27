import XCTest
@testable import BrainiacLink

/// Le letture nuove (skill, domande, identità, rinomina) lette come le legge
/// la scheda Flutter, sulle stesse fixture che leggono i test Dart.
final class PhoneNewReadsTests: XCTestCase {
    private func fixture(_ name: String) throws -> LinkJSON {
        let value = try Fixtures.load(name)
        return try JSONDecoder().decode(LinkJSON.self, from: JSONEncoder().encode(value))
    }

    func testSkillsListFixtureParsesAsTheFixtureSays() throws {
        let file = try fixture("session_skills_list")
        let result = try XCTUnwrap(file["message"]?["result"])
        let expected = try XCTUnwrap(file["expect"]?["skills"]?.array)
        let skills = SessionResults.skills(from: result)
        XCTAssertEqual(skills.count, expected.count)
        for (skill, want) in zip(skills, expected) {
            XCTAssertEqual(skill.name, want["name"]?.string)
            XCTAssertEqual(skill.description, want["description"]?.string)
        }
    }

    func testSkillBodyFixtureParsesAsTheFixtureSays() throws {
        let file = try fixture("session_skills_get")
        let result = try XCTUnwrap(file["message"]?["result"])
        let expected = try XCTUnwrap(file["expect"])
        let body = try XCTUnwrap(SessionResults.skillBody(from: result))
        XCTAssertEqual(body.name, expected["name"]?.string)
        XCTAssertEqual(body.content, expected["content"]?.string)
        XCTAssertEqual(body.truncated, expected["truncated"]?.bool)
    }

    func testInteractionsFixtureParsesAsTheFixtureSays() throws {
        let file = try fixture("session_interactions_list")
        let result = try XCTUnwrap(file["message"]?["result"])
        let expected = try XCTUnwrap(file["expect"]?.array)
        let items = SessionResults.interactions(from: result)
        XCTAssertEqual(items.count, expected.count)
        XCTAssertTrue(SessionResults.canAnswer(from: result))
        for (item, want) in zip(items, expected) {
            XCTAssertEqual(item.id, want["id"]?.string)
            XCTAssertEqual(item.isApproval, want["isApproval"]?.bool)
            XCTAssertEqual(item.answerable, want["answerable"]?.bool)
            XCTAssertEqual(item.project, want["project"]?.string)
            XCTAssertEqual(item.sessionId, want["sessionId"]?.string)
            XCTAssertEqual(item.questions.count, Int(want["questions"]?.int ?? -1))
            let labels = item.questions.flatMap { $0.options.map(\.label) }
            XCTAssertEqual(labels, (want["options"]?.array ?? []).compactMap { $0.string })
            XCTAssertEqual(item.handoff?.site, want["handoffSite"]?.string)
        }
    }

    func testBrowserPageFixtureParsesAsTheFixtureSays() throws {
        let file = try fixture("session_browser_view")
        let page = try XCTUnwrap(PhoneBrowserPage.parse(XCTUnwrap(file["message"]?["result"])))
        let expected = try XCTUnwrap(file["expect"])
        XCTAssertEqual(page.jpeg.count, Int(expected["bytes"]?.int ?? -1))
        XCTAssertEqual(page.width, 1280)
        XCTAssertEqual(page.height, 720)
        XCTAssertEqual(page.site, expected["site"]?.string)
        XCTAssertEqual(page.secure, expected["secure"]?.bool)
        XCTAssertEqual(page.field, expected["field"]?.string)
        XCTAssertEqual(.object(BrowserTouch.tap(x: 640, y: 360).params(id: "h1")), file["input"])
        XCTAssertNil(PhoneBrowserPage.parse(.object(["jpeg": .string("/9j/2Q==")])))
    }

    func testApprovalCarriesNoDetailAndNoOptions() throws {
        let file = try fixture("session_interactions_list")
        let result = try XCTUnwrap(file["message"]?["result"])
        let approval = try XCTUnwrap(SessionResults.interactions(from: result).first { $0.isApproval })
        XCTAssertTrue(approval.questions.isEmpty)
        XCTAssertFalse(approval.answerable)
    }

    func testIdentityFixtureParsesAsTheFixtureSays() throws {
        let file = try fixture("session_project_identity")
        let result = try XCTUnwrap(file["message"]?["result"])
        let expected = try XCTUnwrap(file["expect"])
        let identity = try XCTUnwrap(SessionResults.identity(from: result))
        XCTAssertEqual(identity.name, expected["name"]?.string)
        XCTAssertEqual(identity.tagline, expected["tagline"]?.string)
        XCTAssertEqual(identity.primary, expected["primary"]?.string)
        XCTAssertEqual(identity.hasPngLogo || identity.hasSvgLogo, expected["hasLogo"]?.bool)
        XCTAssertEqual(identity.fontDisplay, expected["fontDisplay"]?.string)
        XCTAssertNil(identity.fontBody)
    }

    func testIdentityNullIsNoIdentity() throws {
        let result = LinkJSON.object(["identity": .null])
        XCTAssertNil(SessionResults.identity(from: result))
    }

    func testRenameFixtureParsesAsTheFixtureSays() throws {
        let file = try fixture("session_chat_rename")
        let result = try XCTUnwrap(file["message"]?["result"])
        XCTAssertEqual(SessionResults.renamedTitle(from: result), file["expect"]?["title"]?.string)
    }

    func testLogoFixtureParsesAsTheFixtureSays() throws {
        let file = try fixture("session_project_logo")
        let result = try XCTUnwrap(file["message"]?["result"])
        let expected = try XCTUnwrap(file["expect"])
        let logo = try XCTUnwrap(SessionResults.logo(from: result))
        XCTAssertEqual(logo.bytes.count, expected["byteCount"]?.int)
        XCTAssertEqual(Int(logo.width), expected["width"]?.int)
        XCTAssertEqual(Int(logo.height), expected["height"]?.int)
        // La firma PNG: il telefono riceve un PNG vero.
        XCTAssertEqual(Array(logo.bytes.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    func testMissingLogoIsNil() {
        XCTAssertNil(SessionResults.logo(from: .object(["logo": .null])))
    }

    func testQuestionWithoutTextIsDropped() {
        XCTAssertNil(PhoneQuestionItem.parse(.object(["header": .string("h")])))
    }
}

extension PhoneNewReadsTests {
    func testChatStopFixtureParsesAsTheFixtureSays() throws {
        let file = try fixture("session_chat_stop")
        let result = try XCTUnwrap(file["message"]?["result"])
        XCTAssertEqual(SessionResults.stopped(from: result), file["expect"]?["stopped"]?.string)
        let variants = try XCTUnwrap(file["variants"]?.array)
        XCTAssertEqual(SessionResults.stopped(from: variants[0]), "task")
        XCTAssertNil(SessionResults.stopped(from: variants[1]))
    }

    func testChatsPreviewFixtureParsesAsTheFixtureSays() throws {
        let file = try fixture("session_chats_list_preview")
        let result = try XCTUnwrap(file["message"]?["result"])
        let expected = try XCTUnwrap(file["expect"]?.array)
        let chats = SessionResults.chats(from: result)
        XCTAssertEqual(chats.count, expected.count)
        for (chat, want) in zip(chats, expected) {
            XCTAssertEqual(chat.id, want["id"]?.string)
            XCTAssertEqual(chat.preview, want["preview"]?.string)
            XCTAssertEqual(chat.running, want["running"]?.bool)
        }
    }

    func testStatusFixtureParsesAsTheFixtureSays() throws {
        let file = try fixture("session_status")
        let result = try XCTUnwrap(file["message"]?["result"])
        let expected = try XCTUnwrap(file["expect"])
        let status = try XCTUnwrap(SessionResults.status(from: result))
        XCTAssertEqual(status.busy, expected["busy"]?.bool)
        XCTAssertEqual(status.agents.count, expected["agents"]?.int)
        XCTAssertEqual(status.agents.first?.status, expected["agentStatus"]?.string)
        XCTAssertEqual(status.agents.first?.subagents.count, expected["subagents"]?.int)
        XCTAssertEqual(status.services.count, expected["services"]?.int)
        XCTAssertEqual(status.internet?.rawValue, expected["internet"]?.string)
        XCTAssertEqual(status.internet?.works, false)
        XCTAssertEqual(status.cpu, expected["cpu"]?.int)
        XCTAssertEqual(status.memory, expected["memory"]?.int)
        XCTAssertEqual(status.disk, expected["disk"]?.int)
        XCTAssertEqual(status.errors.count, expected["errors"]?.int)
        XCTAssertEqual(status.errors.first?.where_, expected["errorWhere"]?.string)
        XCTAssertEqual(status.engine?.busy, expected["engineBusy"]?.bool)
        XCTAssertEqual(status.engine?.model, expected["engineModel"]?.string)
        if case .number(let rate)? = expected["engineTokensPerSecond"] {
            XCTAssertEqual(status.engine?.tokensPerSecond, rate)
        } else {
            XCTFail("manca engineTokensPerSecond")
        }
    }

    func testProjectsLogoFlagIsReadFromTheFixture() throws {
        let file = try fixture("session_projects_list")
        let result = try XCTUnwrap(file["message"]?["result"])
        let expected = try XCTUnwrap(file["expect"]?["projects"]?.array)
        let projects = SessionResults.projects(from: result)
        XCTAssertEqual(projects.first?.hasLogo, expected.first?["logo"]?.bool)
        XCTAssertEqual(projects.last?.hasLogo, false)
    }

    func testEngineWithoutBoolBusyIsNil() {
        XCTAssertNil(PhoneEngineItem.parse(.object(["model": .string("m")])))
        XCTAssertNil(PhoneEngineItem.parse(.object(["busy": .string("yes")])))
    }

    func testEngineRateIsReadOnlyWhenItIsANumber() {
        let engine = PhoneEngineItem.parse(.object(["busy": .bool(true), "tokensPerSecond": .string("fast")]))
        XCTAssertNotNil(engine)
        XCTAssertNil(engine?.tokensPerSecond)
    }

    func testProjectOverviewFixtureParsesAsTheFixtureSays() throws {
        let file = try fixture("session_project_overview")
        let result = try XCTUnwrap(file["message"]?["result"])
        let expected = try XCTUnwrap(file["expect"])
        let overview = try XCTUnwrap(SessionResults.overview(from: result))
        XCTAssertEqual(overview.apps, (expected["apps"]?.array ?? []).compactMap { $0.string })
        XCTAssertEqual(overview.folders.map(\.name), (expected["folders"]?.array ?? []).compactMap { $0.string })
        XCTAssertEqual(overview.recent.map(\.path), (expected["recent"]?.array ?? []).compactMap { $0.string })
        XCTAssertEqual(overview.gitChanges, expected["gitChanges"]?.int)
        XCTAssertEqual(overview.canRunAgent, expected["canRunAgent"]?.bool)
    }

    func testProjectOverviewWithoutFieldsStillParses() {
        let overview = PhoneProjectOverview.parse(.object([:]))
        XCTAssertEqual(overview?.apps, [])
        XCTAssertNil(overview?.gitChanges)
        XCTAssertEqual(overview?.canRunAgent, false)
        XCTAssertNil(PhoneProjectOverview.parse(.string("no")))
    }
}
