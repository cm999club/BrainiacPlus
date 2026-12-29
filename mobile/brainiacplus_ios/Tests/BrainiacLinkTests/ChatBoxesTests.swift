import XCTest
@testable import BrainiacLink

/// I box sotto una risposta e le domande già chiuse, sulle fixture che
/// leggono anche i test Dart.
final class ChatBoxesTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Rome")!
        return calendar
    }

    /// 27/12/2026, le 17 a Roma.
    private let now = Date(timeIntervalSince1970: 1_798_387_200)

    private func json(_ value: JSONValue?) throws -> LinkJSON {
        try JSONDecoder().decode(LinkJSON.self, from: JSONEncoder().encode(XCTUnwrap(value)))
    }

    private func box(_ name: String) throws -> ChatBox {
        try XCTUnwrap(ChatBox.parse(json(Fixtures.load("session_chat_boxes")["boxes"]?[name])), name)
    }

    func testEveryBoxIsReadAndNamedAsOnTheComputer() throws {
        let file = try Fixtures.load("session_chat_boxes")
        guard case .object(let wanted)? = file["headlines"], case .object(let boxes)? = file["boxes"] else {
            return XCTFail("fixture")
        }
        XCTAssertEqual(Set(wanted.keys), Set(boxes.keys))
        for (name, headline) in wanted {
            let box = try box(name)
            XCTAssertEqual(BoxCopy.headline(box), headline.string, name)
            XCTAssertFalse(BoxCopy.name(box).isEmpty, name)
            XCTAssertFalse(box.icon.isEmpty, name)
        }
    }

    func testCalendarSaysDaysAndHours() throws {
        let rows = try box("calendario").rows
        XCTAssertEqual(rows.map { BoxCopy.weekday($0.at!, now: now, calendar: calendar) }, ["Domani", "Domani", "mer"])
        XCTAssertEqual(rows.map { BoxCopy.hours($0, now: now, calendar: calendar) }, [
            "11:00 – 12:30", "20:00 – 22:00", "mer 30 dic – ven 1 gen 2027",
        ])
        XCTAssertEqual(BoxCopy.facts(rows[0]).map(\.text), ["Via Roma 1, Milano", "2 invitati"])
        XCTAssertEqual(rows[0].action.map(BoxCopy.action), "Entra in Meet")
        XCTAssertTrue(rows[1].flags.contains("cancelled"))
        XCTAssertEqual(
            try BoxCopy.moment(XCTUnwrap(box("fatto").rows.first), now: now, calendar: calendar),
            "Domani, 11:00 – 12:30")
        XCTAssertEqual(
            try box("attivita").rows.first?.at.map { BoxCopy.day($0, now: now, calendar: calendar) }, "mar 29 dic")
    }

    func testTheOtherFactsAreWords() throws {
        let chats = try box("whatsapp").rows
        XCTAssertEqual(chats.map { BoxCopy.recent($0.at!, now: now, calendar: calendar) }, ["18:04", "17:40", "Ieri"])
        XCTAssertNil(chats[1].link, "un gruppo non ha un indirizzo")
        XCTAssertEqual(try box("conversazione").rows.map { $0.flags.contains("mine") }, [false, true, false])
        let route = try box("percorso").rows
        XCTAssertEqual(route.compactMap(BoxCopy.trip), ["1 h 42 min", "1 h 55 min"])
        XCTAssertEqual(route.compactMap(BoxCopy.distance), ["143 km", "151 km"])
        XCTAssertEqual(BoxCopy.facts(route[0]).map(\.text), ["Da Milano"])
        XCTAssertEqual(try box("meteo").rows.first.map { BoxCopy.facts($0).map(\.text) }, [
            "Pioggia 70%", "Umidità 81%", "Vento 12 km/h",
        ])
        XCTAssertTrue(try BoxCopy.file(XCTUnwrap(box("drive").rows.last), now: now, calendar: calendar).hasSuffix("2.4 MB"))
        let sql = try box("database")
        XCTAssertEqual(sql.rows.map(BoxCopy.change), [
            "tabella · 4 colonne", "colonna · in camere", "accesso protetto",
            "regola di accesso · in prenotazioni", "colonna · in camere",
        ])
        XCTAssertTrue(sql.flags.contains("losesData"))
        XCTAssertEqual(try box("github").rows.first.map { BoxCopy.facts($0).map(\.text) }, ["main", "3 commit"])
        XCTAssertEqual(try box("gitlab").rows.first.map { BoxCopy.facts($0).map(\.text) }, [
            "main", "12 commit", "Interno: lo vede chi ha un account lì",
        ])
        XCTAssertEqual(try BoxCopy.name(box("gitlab")), "git.example.com")
    }

    func testInstagramSaysWhatWentOutAndHowItGoes() throws {
        let out = try box("instagram")
        XCTAssertEqual(BoxCopy.outcome(out), true)
        XCTAssertEqual(out.link?.absoluteString, "https://www.instagram.com/reel/Prova123/")
        XCTAssertEqual(out.rows.first?.title, "@casa.di.prova")
        XCTAssertEqual(out.rows.first.map { BoxCopy.facts($0).map(\.text) }, [
            "Reel · domani.mp4", "con @bottega_di_prova",
        ])
        XCTAssertFalse(out.flags.contains("captionLost"))
        let last = try box("instagram-ultimi").rows
        XCTAssertEqual(last.map { BoxCopy.facts($0).map(\.text) }, [
            ["1284 mi piace", "37 commenti"], ["96 mi piace", "1 commento"], ["4 commenti"],
        ])
        XCTAssertEqual(last.map { BoxCopy.recent($0.at!, now: now, calendar: calendar) }, ["19:01", "Ieri", "gio 24 dic"])
    }

    func testTablesAndBars() throws {
        let sheet = try XCTUnwrap(box("fogli").table)
        XCTAssertEqual(sheet.columns, ["Voce", "Mese", "Euro"])
        XCTAssertEqual(sheet.numeric, [2])
        XCTAssertNil(sheet.bars)
        let bars = try XCTUnwrap(box("analytics").table?.bars)
        XCTAssertEqual(bars.first, 1)
        XCTAssertEqual(bars.count, 5)
    }

    func testABoxOpensOnlyRealWebPages() {
        for bad in ["javascript:alert(1)", "tel:12", "https://nome:chiave@example.org/", "https://localhost/", "file:///etc/hosts"] {
            XCTAssertNil(ChatBox.link(.string(bad)), bad)
        }
        XCTAssertNotNil(ChatBox.link(.string("https://www.example.org/a")))
        XCTAssertNil(ChatBox.parse(.object(["key": .string("k"), "kind": .string("domani-nuovo")])))
    }

    func testBoxesFollowTheAnswerOnceEach() throws {
        let first = try box("whatsapp"), second = try box("web")
        var grouper = ChatGrouper()
        let entries = grouper.entries([
            PhoneChatMessage(id: "1", role: "user", content: "?"),
            PhoneChatMessage(id: "2", role: "assistant", content: "**✓ WhatsApp** · ok", run: .step, boxes: [first, second]),
            PhoneChatMessage(id: "3", role: "assistant", content: "**✓ WhatsApp** · ok", run: .step, boxes: [first]),
            PhoneChatMessage(id: "4", role: "assistant", content: "Ecco.", run: .report),
        ])
        guard case .turn(_, let turn)? = entries.last else { return XCTFail("turn") }
        XCTAssertEqual(turn.boxes, [second, first])
        XCTAssertEqual(turn.answer, "Ecco.")
        // Il testo che cresce non perde i box.
        XCTAssertEqual(PhoneChatMessage(id: "2", role: "assistant", content: "", boxes: [first]).withContent("a").boxes, [first])
    }

    func testClosedQuestionsKeepTheChoice() throws {
        let file = try Fixtures.load("session_chat_read")
        let messages = try PhoneChatPage.parse(json(file["message"]?["result"])).messages
        guard case .array(let rows)? = file["expect"]?["messages"] else { return XCTFail("fixture") }
        for (message, row) in zip(messages, rows) {
            var wanted: [String]?
            if case .array(let lines)? = row["answers"] { wanted = lines.compactMap(\.string) }
            XCTAssertEqual(message.record?.answers, wanted, message.id)
        }
        XCTAssertEqual(ChatRecord.parse(.object([
            "kind": .string("question"), "answer": .object(["skipped": .bool(true)]),
        ]))?.outcome, .undecided)
        XCTAssertEqual(ChatRecord.parse(.object([
            "kind": .string("approval"), "answer": .object(["approval": .string("never")]),
        ]))?.outcome, .denied)
    }

    func testRecommendedPreviewAndSkip() throws {
        let file = try Fixtures.load("session_interactions_list")
        let items = try SessionResults.interactions(from: json(file["message"]?["result"]))
        guard case .array(let rows)? = file["expect"] else { return XCTFail("fixture") }
        for (item, row) in zip(items, rows) {
            let best = item.questions.flatMap(\.options).first(where: \.isRecommended)
            XCTAssertEqual(best?.label, row["recommended"]?.string, item.id)
            XCTAssertEqual(best?.preview, row["preview"]?.string, item.id)
            XCTAssertEqual(item.canSkip, row["canSkip"] == .bool(true), item.id)
        }
        XCTAssertEqual(InteractionAnswerParams.skip(id: "q1"), ["id": .string("q1"), "skipped": .bool(true)])
    }
}
