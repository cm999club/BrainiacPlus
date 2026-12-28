import XCTest
@testable import BrainiacLink

/// La chat col computer dall'iPhone: messaggi, eventi, trascrizione e
/// risposte alle domande, sulle fixture che leggono anche i test Dart.
final class ChatModelsTests: XCTestCase {
    private func json(_ value: JSONValue?) throws -> LinkJSON {
        try JSONDecoder().decode(LinkJSON.self, from: JSONEncoder().encode(XCTUnwrap(value)))
    }

    func testChatReadFixtureParsesAsTheFixtureSays() throws {
        let file = try Fixtures.load("session_chat_read")
        let page = PhoneChatPage.parse(try json(file["message"]?["result"]))
        let expected = try XCTUnwrap(file["expect"])
        XCTAssertEqual(page.more, expected["more"] == .bool(true))
        let rows = try XCTUnwrap(expected["messages"].flatMap { value -> [JSONValue]? in
            if case .array(let rows) = value { return rows }
            return nil
        })
        XCTAssertEqual(page.messages.map(\.id), rows.compactMap { $0["id"]?.string })
        for (message, row) in zip(page.messages, rows) {
            XCTAssertEqual(message.isUser, row["isUser"] == .bool(true), message.id)
            XCTAssertEqual(message.isError, row["error"] == .bool(true), message.id)
            XCTAssertEqual(message.run?.rawValue, row["run"]?.string, message.id)
            XCTAssertEqual(message.ms, row["ms"]?.int, message.id)
        }
        // Una run è una risposta sola, con le stesse voci di Android.
        var grouper = ChatGrouper()
        let turns = grouper.entries(page.messages).compactMap { entry -> (String, AgentTurn)? in
            if case .turn(let id, let turn) = entry { return (id, turn) }
            return nil
        }
        guard case .array(let wanted)? = expected["turns"] else { return XCTFail("turns") }
        XCTAssertEqual(turns.count, wanted.count)
        for ((id, turn), row) in zip(turns, wanted) {
            XCTAssertEqual(id, row["id"]?.string)
            XCTAssertEqual(turn.answer, row["answer"]?.string)
            XCTAssertEqual(turn.isRunning, row["running"] == .bool(true))
            guard case .array(let tools)? = row["tools"] else { return XCTFail("tools") }
            XCTAssertEqual(turn.outcomes.map(\.target), tools.map { $0["target"]?.string })
            XCTAssertEqual(turn.outcomes.map(\.isOk), tools.map { $0["ok"] == .bool(true) })
            XCTAssertEqual(turn.outcomes.map(\.output), tools.map { $0["output"]?.string })
        }
        XCTAssertNotNil(page.messages.first?.at)
    }

    func testChatMessageEventAndDone() throws {
        let file = try Fixtures.load("session_event_chat_message")
        let frame = try XCTUnwrap(SessionFrame.decode(XCTUnwrap(file["message"]).jsonText))
        guard case .event(let name, let data) = frame,
              case .message(let ref, let message)? = ChatEvent.parse(name: name, data: data)
        else { return XCTFail("chat.message non letto") }
        let expected = try XCTUnwrap(file["expect"])
        XCTAssertNil(ref.project)
        XCTAssertTrue(expected["project"]?.isNull == true)
        XCTAssertEqual(ref.sessionId, expected["sessionId"]?.string)
        XCTAssertEqual(message.id, expected["messageId"]?.string)
        XCTAssertFalse(message.isUser)

        let done = try XCTUnwrap(SessionFrame.decode(XCTUnwrap(file["done"]).jsonText))
        guard case .event(let doneName, let doneData) = done else { return XCTFail("chat.done non letto") }
        XCTAssertEqual(ChatEvent.parse(name: doneName, data: doneData), .done(ref))
    }

    func testDeltaAndBusyEvents() throws {
        let delta = try XCTUnwrap(SessionFrame.decode(Fixtures.load("session_event_delta")["message"]!.jsonText))
        guard case .event(let name, let data) = delta,
              case .delta(let ref, let messageId, let text)? = ChatEvent.parse(name: name, data: data)
        else { return XCTFail("chat.delta non letto") }
        XCTAssertEqual(ref.sessionId, "sm3k9x2a")
        XCTAssertEqual(messageId, "m41")
        XCTAssertEqual(text, "Il livello 4 si apre da")

        let busyFile = try Fixtures.load("session_event_busy")
        let busy = try XCTUnwrap(SessionFrame.decode(XCTUnwrap(busyFile["message"]).jsonText))
        guard case .event(let busyName, let busyData) = busy else { return XCTFail("busy non letto") }
        XCTAssertEqual(ChatEvent.parse(name: busyName, data: busyData), .busy(true))
        XCTAssertEqual(busyFile["expect"]?["running"], .bool(true))
        XCTAssertNil(ChatEvent.parse(name: "target.changed", data: .object([:])))
    }

    func testFocusFixture() throws {
        let file = try Fixtures.load("session_focus_get")
        let focus = PhoneFocus.parse(try json(file["message"]?["result"]))
        XCTAssertEqual(focus.chat, PhoneChatRef(project: file["expect"]?["project"]?.string, sessionId: "b"))
        XCTAssertFalse(focus.busy)
        XCTAssertNil(PhoneFocus.parse(.object(["busy": .bool(true)])).chat)
    }

    func testAgentAccessFixture() throws {
        let file = try Fixtures.load("session_agent_access")
        let access = PhoneAgentAccess.parse(try json(file["message"]?["result"]))
        let expected = try XCTUnwrap(file["expect"])
        XCTAssertEqual(access.allowed, expected["allowed"] == .bool(true))
        XCTAssertEqual(access.mode, expected["mode"]?.string)
        XCTAssertEqual(access.asking, expected["asking"] == .bool(true))
        XCTAssertEqual(access.refused, expected["refused"] == .bool(true))
        XCTAssertEqual(access.works, expected["works"] == .bool(true))
        let frame = try XCTUnwrap(SessionFrame.decode(XCTUnwrap(file["event"]).jsonText))
        guard case .event(let name, _) = frame else { return XCTFail("event") }
        XCTAssertEqual(name, "agent.access")
    }

    func testAgentWorksOnlyWithThePermissionAndInAgentMode() {
        func works(_ allowed: Bool, _ mode: String) -> Bool {
            PhoneAgentAccess.parse(.object(["allowed": .bool(allowed), "mode": .string(mode)])).works
        }
        XCTAssertTrue(works(true, "agent"))
        XCTAssertFalse(works(true, "chat"))
        XCTAssertFalse(works(true, "plan"))
        XCTAssertFalse(works(false, "agent"))
    }

    func testTranscriptKeepsTheLiveReplyAcrossAReload() {
        var transcript = ChatTranscript()
        transcript.load(PhoneChatPage(messages: [
            PhoneChatMessage(id: "a", role: "user", content: "ciao"),
        ], more: true))
        XCTAssertTrue(transcript.more)
        transcript.receive(PhoneChatMessage(id: "b", role: "assistant", content: ""))
        transcript.apply(messageId: "b", text: "Ciao, dimmi")
        // Una lettura che non ha ancora la risposta: la risposta resta.
        transcript.load(PhoneChatPage(messages: [
            PhoneChatMessage(id: "a", role: "user", content: "ciao"),
        ], more: true))
        XCTAssertEqual(transcript.messages.map(\.id), ["a", "b"])
        XCTAssertEqual(transcript.messages.last?.content, "Ciao, dimmi")
        // La lettura che la porta salvata vince.
        transcript.load(PhoneChatPage(messages: [
            PhoneChatMessage(id: "a", role: "user", content: "ciao"),
            PhoneChatMessage(id: "b", role: "assistant", content: "Ciao, dimmi pure."),
        ], more: true))
        XCTAssertEqual(transcript.messages.map(\.content), ["ciao", "Ciao, dimmi pure."])
        // Un delta di un messaggio mai visto diventa un messaggio del Core.
        transcript.apply(messageId: "c", text: "…")
        XCTAssertEqual(transcript.messages.last?.role, "assistant")
    }

    func testTranscriptPrependsOlderAndKeepsThemOnReload() {
        var transcript = ChatTranscript()
        transcript.load(PhoneChatPage(messages: [
            PhoneChatMessage(id: "c", role: "user", content: "3"),
            PhoneChatMessage(id: "d", role: "assistant", content: "4"),
        ], more: true))
        XCTAssertEqual(transcript.oldestId, "c")
        transcript.prepend(PhoneChatPage(messages: [
            PhoneChatMessage(id: "a", role: "user", content: "1"),
            PhoneChatMessage(id: "b", role: "assistant", content: "2"),
            PhoneChatMessage(id: "c", role: "user", content: "3"),
        ], more: false))
        XCTAssertEqual(transcript.messages.map(\.id), ["a", "b", "c", "d"])
        XCTAssertFalse(transcript.more)
        transcript.load(PhoneChatPage(messages: [
            PhoneChatMessage(id: "c", role: "user", content: "3"),
            PhoneChatMessage(id: "d", role: "assistant", content: "4"),
            PhoneChatMessage(id: "e", role: "user", content: "5"),
        ], more: true))
        XCTAssertEqual(transcript.messages.map(\.id), ["a", "b", "c", "d", "e"])
        XCTAssertFalse(transcript.more, "i più vecchi sono già tutti qui")
    }

    func testComposeAndRefParams() {
        XCTAssertNil(ChatCompose.cleaned("  \n "))
        XCTAssertEqual(ChatCompose.cleaned("  ciao "), "ciao")
        let free = ChatCompose.sendParams(PhoneChatRef(project: nil, sessionId: "c7"), text: "ciao")
        XCTAssertEqual(free["project"], .null)
        XCTAssertEqual(free["sessionId"], .string("c7"))
        XCTAssertEqual(free["text"], .string("ciao"))
        let sendFixture = try? Fixtures.load("session_call")
        let params = ChatCompose.sendParams(
            PhoneChatRef(project: "/home/genna/sviluppo/rete7", sessionId: "sm3k9x2a"),
            text: "apri il livello 4"
        )
        let call = SessionCall(id: 7, method: "chat.send", params: params)
        XCTAssertEqual(try JSONValue.parse(LinkEncoding.encode(call)), sendFixture?["message"])
    }

    func testSinceIsSaidLikeAPerson() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(ChatCopy.since(now, now: now), "adesso")
        XCTAssertEqual(ChatCopy.since(now.addingTimeInterval(-300), now: now), "5 min fa")
        XCTAssertEqual(ChatCopy.since(now.addingTimeInterval(-3600), now: now), "1 ora fa")
        XCTAssertEqual(ChatCopy.since(now.addingTimeInterval(-86_400 * 1.5), now: now), "ieri")
        XCTAssertEqual(ChatCopy.since(now.addingTimeInterval(-86_400 * 3), now: now), "3 giorni fa")
    }

    // MARK: - Risposte alle domande

    func testFreeTextAnswerMatchesTheFixture() throws {
        let questions = try Fixtures.load("session_interactions_list")
        let items = SessionResults.interactions(from: try json(questions["message"]?["result"]))
        let question = try XCTUnwrap(items.first { $0.answerable })
        let asked = try XCTUnwrap(question.questions.first?.question)
        // Solo il testo, senza scelta: basta, dove c'è «Altro…».
        XCTAssertTrue(InteractionAnswerParams.isComplete(question, picks: [:], texts: [asked: " Verde bosco, come il logo "]))
        XCTAssertFalse(InteractionAnswerParams.isComplete(question, picks: [:], texts: [asked: "   "]))
        XCTAssertFalse(InteractionAnswerParams.isComplete(
            question, picks: [:], texts: [asked: String(repeating: "a", count: InteractionAnswerParams.maxText + 1)]
        ))

        let file = try Fixtures.load("session_interaction_answer_text")
        let params = InteractionAnswerParams.make(id: question.id, picks: [:], texts: [asked: " Verde bosco, come il logo "])
        let call = SessionCall(id: 14, method: "interaction.answer", params: params)
        XCTAssertEqual(try JSONValue.parse(LinkEncoding.encode(call)), file["message"])
        XCTAssertEqual(file["expect"]?["id"]?.string, question.id)
    }

    func testTextIsRefusedWhereOtherIsOff() {
        let item = PhoneInteractionItem(
            id: "q", isApproval: false, title: "t", project: nil, sessionId: nil,
            questions: [PhoneQuestionItem(header: "", question: "Sì?", options: [PhoneOptionItem(label: "Sì", description: nil)], multiSelect: false, allowText: false)]
        )
        XCTAssertFalse(InteractionAnswerParams.isComplete(item, picks: [:], texts: ["Sì?": "forse"]))
        XCTAssertTrue(InteractionAnswerParams.isComplete(item, picks: ["Sì?": ["Sì"]]))
        XCTAssertNil(InteractionAnswerParams.make(id: "q", picks: ["Sì?": ["Sì"]], texts: ["Sì?": "  "])["texts"])
    }

    func testWhatsappSendIsDecidedFromThePhone() throws {
        let file = try Fixtures.load("session_interactions_phone_decides")
        let result = try json(file["message"]?["result"])
        XCTAssertTrue(SessionResults.canAnswer(from: result))
        let item = try XCTUnwrap(SessionResults.interactions(from: result).first)
        let expected = try XCTUnwrap(file["expect"])
        XCTAssertEqual(item.id, expected["id"]?.string)
        XCTAssertTrue(item.isApproval)
        XCTAssertTrue(item.phoneDecides)
        XCTAssertFalse(item.answerable)
        XCTAssertEqual(item.detail, expected["detail"]?.string)
        let call = SessionCall(id: 16, method: "interaction.answer", params: InteractionAnswerParams.decide(id: item.id, approve: true))
        XCTAssertEqual(try JSONValue.parse(LinkEncoding.encode(call)), file["answer"])
    }
}
