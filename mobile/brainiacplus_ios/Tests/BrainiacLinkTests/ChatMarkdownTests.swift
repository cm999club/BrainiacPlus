import XCTest
@testable import BrainiacLink

final class ChatMarkdownTests: XCTestCase {
    func testBlocks() {
        let blocks = MarkdownBlock.parse("""
        Ecco.
        Due righe.

        ## Cosa ho cambiato
        - uno
          e il seguito
          - annidato
        - [x] fatto
        2. due

        ---
        > [!TIP] Prova
        > ancora

        | A | B |
        |---|---|
        | 1 | 2 |
        ```dart
        # non un titolo
        ```
        """)
        XCTAssertEqual(blocks, [
            .paragraph("Ecco.\nDue righe."),
            .heading(2, "Cosa ho cambiato"),
            .item(marker: nil, depth: 0, checked: nil, "uno\ne il seguito"),
            .item(marker: nil, depth: 1, checked: nil, "annidato"),
            .item(marker: nil, depth: 0, checked: true, "fatto"),
            .item(marker: "2.", depth: 0, checked: nil, "due"),
            .rule,
            .quote(callout: "tip", "Prova\nancora"),
            .table([["A", "B"], ["1", "2"]]),
            .code(language: "dart", "# non un titolo"),
        ])
    }

    func testStreamingAndLongerFences() {
        XCTAssertEqual(MarkdownBlock.parse("```\nlet a"), [.code(language: nil, "let a")])
        XCTAssertEqual(
            MarkdownBlock.parse("````md\n```\nx\n```\n````"), [.code(language: "md", "```\nx\n```")])
        XCTAssertEqual(MarkdownBlock.parse(""), [])
    }

    func testInline() {
        XCTAssertEqual(MarkdownSpan.parse("Il **gol** e `x*y*` *no* ~~via~~"), [
            MarkdownSpan("Il "), MarkdownSpan("gol", .bold), MarkdownSpan(" e "), MarkdownSpan("x*y*", .code),
            MarkdownSpan(" "), MarkdownSpan("no", .italic), MarkdownSpan(" "), MarkdownSpan("via", .strike),
        ])
        let links = MarkdownSpan.parse("[qui](https://a.it/x) o https://b.it.")
        XCTAssertEqual(links.map(\.text), ["qui", " o ", "https://b.it", "."])
        XCTAssertEqual(links[0].webLink?.absoluteString, "https://a.it/x")
        XCTAssertNil(MarkdownSpan.parse("[apri](file:///etc/passwd)")[0].webLink)
        XCTAssertEqual(MarkdownSpan.parse("2 * 3 * 4"), [MarkdownSpan("2 * 3 * 4")])
    }

    func testArtifacts() {
        let parts = ReplyPart.split(
            "Ecco.\n\n<artifact title=\"Il menu\" type=\"markdown\">\n# Menu\n</artifact>\n\nVa bene?")
        XCTAssertEqual(parts.count, 3)
        guard case .artifact(let menu) = parts[1] else { return XCTFail("artefatto") }
        XCTAssertEqual(menu.title, "Il menu")
        XCTAssertEqual(menu.content, "# Menu")
        XCTAssertTrue(menu.isDocument && menu.isComplete)

        // Mentre arriva si vede già, e in un blocco di codice resta testo.
        guard case .artifact(let half)? = ReplyPart.split("<artifact title='P' type='html'>\n<p>").first
        else { return XCTFail("a metà") }
        XCTAssertFalse(half.isComplete || half.isDocument)
        let example = "```\n<artifact title=\"a\">\nx\n</artifact>\n```"
        XCTAssertEqual(ReplyPart.split(example), [.text(example)])
    }
}

final class ChatTurnsTests: XCTestCase {
    private func message(_ id: String, _ text: String, _ run: PhoneChatMessage.RunPart? = nil) -> PhoneChatMessage {
        PhoneChatMessage(id: id, role: id.hasPrefix("u") ? "user" : "assistant", content: text, run: run)
    }

    private func turn(_ messages: [PhoneChatMessage], running: Bool = false) -> AgentTurn? {
        var grouper = ChatGrouper()
        guard case .turn(_, let turn)? = grouper.entries(messages, running: running).last else { return nil }
        return turn
    }

    func testStepText() {
        let step = AgentStep.parse(id: "s", """
        _Ragionamento spento_

        Leggo.

        **✓ legge** `a.md` · 3 righe
        ````md
        ```
        x
        ```
        ````
        **✓ usa** `google/get_events` · 2 eventi
        **✓ molto** importante
        """)
        XCTAssertEqual(step.prose, "Leggo.")
        XCTAssertEqual(step.outcomes.map(\.title), ["Lettura file", "Google · get events"])
        XCTAssertEqual(step.outcomes.map(\.output), ["```\nx\n```", "2 eventi"])
    }

    func testEmptyFenceAndUnclosedFence() {
        XCTAssertEqual(AgentStep.parse(id: "s", "**✓ legge** `a` · 1 riga\n```\n```").outcomes.map(\.output), [""])
        XCTAssertEqual(AgentStep.parse(id: "s", "**✓ legge** `a` · 2 righe\n```\nx").outcomes.map(\.output), ["x"])
    }

    func testRunningHasNoAnswerYet() {
        let turn = turn([message("s1", "Guardo.\n\n**✓ cerca** `x` · niente", .step)], running: true)
        XCTAssertEqual(turn?.isRunning, true)
        XCTAssertEqual(turn?.answer, "")
    }

    func testRicherProseWinsAndAlarmsStayWhole() {
        let step = message("s1", "**✓ esegue** `ls` · ok", .step)
        let closing = message("s2", "Il punteggio adesso si aggiorna anche all'ultimo secondo.", .step)
        let done = turn([step, closing, message("r", "✅ Fatto\n\nTutto a posto.", .report)])
        XCTAssertEqual(done?.answer, closing.content)
        XCTAssertEqual(done?.steps.count, 1)
        XCTAssertEqual(done?.footnote, "✅ Fatto")

        let stopped = turn([step, closing, message("r", "⏹ Fermato.\n\nA metà.", .report)])
        XCTAssertEqual(stopped?.answer, "⏹ Fermato.\n\nA metà.")
    }

    func testOldComputerStepsAreRecognised() {
        var grouper = ChatGrouper()
        let entries = grouper.entries([
            message("u1", "**✓ esegue** `ls`"), message("a1", "**✓ esegue** `ls` · ok"), message("a2", "**Fatto.**"),
        ])
        XCTAssertEqual(entries.map(\.id), ["u1", "a1", "a2"])
        guard case .turn = entries[1], case .message = entries[2], case .message = entries[0]
        else { return XCTFail("voci") }
    }

    func testAStepThatGrowsIsReadAgain() {
        var grouper = ChatGrouper()
        _ = grouper.entries([message("s1", "**✓ esegue** `a` · ok", .step)], running: true)
        let entries = grouper.entries(
            [message("s1", "**✓ esegue** `a` · ok\n**✓ esegue** `b` · ok", .step)], running: true)
        guard case .turn(_, let turn)? = entries.first else { return XCTFail("run") }
        XCTAssertEqual(turn.outcomes.map(\.target), ["a", "b"])
        XCTAssertEqual(ChatCopy.summary(turn), "Comando")
        XCTAssertEqual(ChatCopy.facts(turn), "2 passaggi")
    }

    func testDaysAndDurations() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Rome"))
        let now = try XCTUnwrap(PhoneChatItem.parseISODate("2026-12-27T12:00:00.000Z"))
        let late = try XCTUnwrap(PhoneChatItem.parseISODate("2026-12-26T22:30:00.000Z"))
        let old = try XCTUnwrap(PhoneChatItem.parseISODate("2026-12-16T09:20:00.000Z"))
        XCTAssertEqual(ChatCopy.day(now, after: late, now: now, calendar: calendar), "Oggi")
        XCTAssertNil(ChatCopy.day(now, after: now, now: now, calendar: calendar))
        XCTAssertEqual(ChatCopy.day(late, after: nil, now: now, calendar: calendar), "Ieri")
        XCTAssertEqual(ChatCopy.day(old, after: nil, now: now, calendar: calendar), "mer 16 dic")
        XCTAssertEqual(ChatCopy.clock(old, calendar: calendar), "10:20")
        XCTAssertEqual([400, 48_200, 60_000, 125_000].map(ChatCopy.duration), ["1 s", "48 s", "1 min", "2 min 5 s"])
    }
}
