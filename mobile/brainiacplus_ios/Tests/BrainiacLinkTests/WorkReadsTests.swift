import XCTest
@testable import BrainiacLink

/// Le letture delle sottopagine contro le fixture del protocollo.
final class WorkReadsTests: XCTestCase {
    private func result(_ name: String) throws -> (LinkJSON, JSONValue) {
        let fixture = try Fixtures.load(name)
        let raw = try XCTUnwrap(fixture["message"]?["result"]).jsonText
        return (try JSONDecoder().decode(LinkJSON.self, from: Data(raw.utf8)), try XCTUnwrap(fixture["expect"]))
    }

    func testMachineFigures() throws {
        let (raw, _) = try result("session_machine_get")
        let figures = try XCTUnwrap(SessionResults.figures(from: raw))
        XCTAssertEqual(figures.gauges.map(\.label), ["Carico"])
        XCTAssertEqual(figures.gauges[0].percent, 12.3, accuracy: 0.001)
        XCTAssertEqual(figures.facts.map(\.value), ["16", "58 °C"])
        XCTAssertEqual(figures.series[0].values, [10, 12.3])
        XCTAssertNil(SessionResults.figures(from: .object([:])), "un computer di prima non manda i numeri")
    }

    func testAGaugeStaysBetweenZeroAndAHundredAndOnePointIsNotATrend() throws {
        let raw = LinkJSON.object([
            "gauges": .array([.object(["label": .string("Carico"), "percent": .number(140)]), .object([:])]),
            "series": .array([.object(["label": .string("Carico"), "values": .array([.number(3)])])]),
        ])
        let figures = try XCTUnwrap(PhoneMachineFigures.parse(raw))
        XCTAssertEqual(figures.gauges.map(\.percent), [100])
        XCTAssertTrue(figures.series.isEmpty)
    }

    func testAutomations() throws {
        let (raw, expect) = try result("session_automations_list")
        let list = try XCTUnwrap(PhoneAutomationList.parse(raw))
        let items = list.automations
        guard case .array(let expected)? = expect["automations"] else { return XCTFail("fixture") }
        XCTAssertEqual(items.map(\.id), expected.compactMap { $0["id"]?.string })
        XCTAssertEqual(items.map(\.standing), [.active, .paused, .unconfirmed])
        XCTAssertEqual(items[0].when, "ogni giorno alle 08:00")
        XCTAssertNil(items[1].when)
        XCTAssertNotNil(items[0].nextRun)
        XCTAssertEqual(items[0].failures, 1)
        XCTAssertEqual(list.canRun, raw["canRun"]?.bool == true)
        XCTAssertEqual(list.canPause, raw["canPause"]?.bool == true)
        XCTAssertNil(PhoneAutomationList.parse(.object([:])))
    }

    func testAReasonThisVersionDoesNotKnowIsStillStopped() throws {
        let raw = LinkJSON.object([
            "id": .string("a"), "active": .bool(true), "status": .string("nuovo"), "blocked": .string("nuovo"),
        ])
        XCTAssertEqual(PhoneAutomationItem.parse(raw)?.standing, .stopped)
    }

    func testFolder() throws {
        let (raw, expect) = try result("session_project_files")
        let listing = try XCTUnwrap(PhoneFolderListing.parse(raw))
        XCTAssertEqual(listing.dir, expect["dir"]?.string)
        XCTAssertEqual(listing.entries.filter(\.isFolder).map(\.path), expect["folders"]?.stringArray)
        XCTAssertEqual(listing.entries.filter { !$0.isFolder }.map(\.path), expect["files"]?.stringArray)
        XCTAssertFalse(listing.truncated)
    }

    func testFilePreview() throws {
        let (raw, expect) = try result("session_project_file")
        let preview = try XCTUnwrap(PhoneFilePreview.parse(raw))
        XCTAssertEqual(preview.path, expect["path"]?.string)
        XCTAssertEqual(preview.content, .text(try XCTUnwrap(expect["text"]?.string), truncated: true))
    }

    func testAPreviewThatIsNotThereSaysWhy() {
        func content(_ extra: [String: LinkJSON]) -> PhoneFilePreview.Content? {
            PhoneFilePreview.parse(.object(extra.merging(["path": .string("a.png")]) { a, _ in a }))?.content
        }
        let png = Data([1, 2, 3])
        XCTAssertEqual(
            content(["image": .object(["base64": .string(png.base64EncodedString())])]), .image(png))
        for extra in [["tooLarge": LinkJSON.bool(true)], ["unreadable": .bool(true)], [:]] {
            guard case .none(let why)? = content(extra) else { return XCTFail("\(extra)") }
            XCTAssertFalse(why.isEmpty)
        }
    }

    func testThreads() throws {
        let (raw, expect) = try result("session_threads_list")
        let list = try XCTUnwrap(PhoneThreadList.parse(raw))
        XCTAssertEqual(list.threads.map(\.id), expect["ids"]?.stringArray)
        XCTAssertEqual(list.threads.map(\.state.rawValue), expect["states"]?.stringArray)
        XCTAssertEqual(list.threads.map(\.canAccept), [true, false])
        XCTAssertTrue(list.canRunAgent)
        XCTAssertNil(PhoneThreadList.parse(.object([:])), "un computer di prima non conosce i lavori")
    }

    func testOneThreadWithItsRounds() throws {
        let (raw, expect) = try result("session_threads_get")
        let thread = try XCTUnwrap(PhoneThreadItem.parse(raw["thread"]))
        XCTAssertEqual(thread.goal, expect["goal"]?.string)
        XCTAssertEqual(thread.rounds.map(\.number), [1, 2])
        XCTAssertEqual(thread.rounds.map(\.summary), [nil, "Ho preparato tre copertine."])
    }

    func testModelLogosFollowTheSameRuleAsTheComputer() throws {
        guard case .array(let logos)? = try Fixtures.load("model_logos")["logos"] else { return XCTFail("fixture") }
        for item in logos {
            let name = try XCTUnwrap(item["model"]?.string)
            XCTAssertEqual(ModelBrand.logo(of: name), item["logo"]?.string, name)
        }
        XCTAssertNil(ModelBrand.logo(of: nil))
    }
}
