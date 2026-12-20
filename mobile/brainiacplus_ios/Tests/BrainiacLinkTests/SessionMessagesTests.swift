import XCTest
@testable import BrainiacLink

/// La sessione dati: richieste e risposte JSON ed eventi spinti, sulle
/// stesse fixture che leggono i test Dart del desktop.
final class SessionMessagesTests: XCTestCase {
    // MARK: handshake

    func testSessionHandshakeEncodesTheFixture() throws {
        let message = try XCTUnwrap(try Fixtures.load("session_request")["message"])
        let hello = SessionHandshake(
            deviceId: try XCTUnwrap(message["deviceId"]?.string),
            token: try XCTUnwrap(message["token"]?.string)
        )
        XCTAssertEqual(try JSONValue.parse(LinkEncoding.encode(hello)), message)
        // Niente audio: nessun formato nel messaggio.
        XCTAssertNil(try JSONValue.parse(LinkEncoding.encode(hello))["rate"])
    }

    func testUnknownDeviceFixtureIsAForgetCredentialsRefusal() throws {
        let fixture = try Fixtures.load("session_unknown_device")
        let message = try XCTUnwrap(fixture["message"])
        // È il telefono scollegato che riprova: il suo messaggio è quello di
        // una sessione normale; è la risposta del desktop a essere un no.
        XCTAssertEqual(message["type"]?.string, "session")
        XCTAssertEqual(fixture["expect"]?["refusal"]?.string, "unknownDevice")
        let reply = HandshakeReply.decode(#"{"ok":false,"refusal":"unknownDevice"}"#)
        guard case .refused(let refused)? = reply else { return XCTFail("rifiuto non letto") }
        XCTAssertEqual(refused.afterwards, .forgetCredentials)
    }

    func testSessionLimitRefusalRetriesLater() throws {
        let reply = HandshakeReply.decode(
            #"{"ok":false,"refusal":"sessionLimit","reason":"Troppe sessioni aperte."}"#
        )
        guard case .refused(let refused)? = reply else { return XCTFail("rifiuto non letto") }
        XCTAssertEqual(refused.refusal, .sessionLimit)
        XCTAssertEqual(refused.reason, "Troppe sessioni aperte.")
        XCTAssertEqual(refused.afterwards, .retryLater)
        XCTAssertFalse(Refusal.sessionLimit.fallbackMessage.isEmpty)
    }

    func testSessionAcceptedIsTheSameOkAsTheStream() {
        XCTAssertEqual(HandshakeReply.decode(#"{"ok":true}"#), .accepted)
    }

    // MARK: richieste

    func testCallEncodesTheFixture() throws {
        let message = try XCTUnwrap(try Fixtures.load("session_call")["message"])
        guard case .object(let params)? = message["params"] else { return XCTFail("params") }
        let call = SessionCall(
            id: try XCTUnwrap(message["id"]?.int),
            method: try XCTUnwrap(message["method"]?.string),
            params: params.mapValues(LinkJSON.init(fixture:))
        )
        XCTAssertEqual(try JSONValue.parse(LinkEncoding.encode(call)), message)
    }

    func testChatSendWithFollowEncodesTheFixture() throws {
        let message = try XCTUnwrap(try Fixtures.load("session_chat_send_follow")["message"])
        guard case .object(let params)? = message["params"] else { return XCTFail("params") }
        let call = SessionCall(
            id: try XCTUnwrap(message["id"]?.int),
            method: try XCTUnwrap(message["method"]?.string),
            params: params.mapValues(LinkJSON.init(fixture:))
        )
        XCTAssertEqual(try JSONValue.parse(LinkEncoding.encode(call)), message)
        XCTAssertEqual(message["params"]?["follow"], .bool(true))
    }

    func testNotActiveErrorFrameKeepsTheCode() throws {
        let message = try XCTUnwrap(try Fixtures.load("session_chat_not_active")["message"])
        let frame = SessionFrame.decode(message.jsonText)
        guard case .failure(let id, let error)? = frame else { return XCTFail("errore non letto") }
        XCTAssertEqual(id, 11)
        XCTAssertEqual(error.code, "notActive")
        XCTAssertFalse(error.isBusy)
    }

    func testCallWithoutParamsStillCarriesAnEmptyObject() throws {
        let text = try LinkEncoding.encode(SessionCall(id: 1, method: "projects.list"))
        let parsed = try JSONValue.parse(text)
        XCTAssertEqual(parsed["params"], .object([:]))
    }

    func testCallCanCarryANullProject() throws {
        // `null` è la chat libera: deve restare null, non sparire.
        let call = SessionCall(id: 2, method: "chats.list", params: ["project": .null])
        let parsed = try JSONValue.parse(LinkEncoding.encode(call))
        XCTAssertEqual(parsed["params"]?["project"], .null)
    }

    // MARK: risposte ed eventi

    func testResultFrameDecodes() throws {
        let message = try XCTUnwrap(try Fixtures.load("session_result")["message"])
        let frame = SessionFrame.decode(message.jsonText)
        XCTAssertEqual(frame, .result(id: 7, value: .object(["accepted": .bool(true)])))
    }

    func testErrorFrameKeepsTheCodeAndTheReason() throws {
        let message = try XCTUnwrap(try Fixtures.load("session_error")["message"])
        let frame = SessionFrame.decode(message.jsonText)
        XCTAssertEqual(
            frame,
            .failure(
                id: 8,
                error: SessionError(
                    code: "busy",
                    reason: "Il Core sta lavorando: aspetta che finisca."
                )
            )
        )
        guard case .failure(_, let error)? = frame else { return }
        XCTAssertTrue(error.isBusy)
    }

    func testInternalErrorHasNoReasonButASentence() {
        let frame = SessionFrame.decode(#"{"id":3,"ok":false,"error":"internal"}"#)
        guard case .failure(let id, let error)? = frame else { return XCTFail("errore non letto") }
        XCTAssertEqual(id, 3)
        XCTAssertEqual(error.code, "internal")
        // Lo schermo non resta muto.
        XCTAssertFalse(error.reason.isEmpty)
    }

    func testEventFrameDecodesAsAChatDelta() throws {
        let message = try XCTUnwrap(try Fixtures.load("session_event_delta")["message"])
        guard case .event(let name, let data)? = SessionFrame.decode(message.jsonText) else {
            return XCTFail("evento non letto")
        }
        XCTAssertEqual(name, "chat.delta")
        let delta = try XCTUnwrap(ChatDelta(data: data))
        XCTAssertEqual(delta.project, "/home/genna/sviluppo/rete7")
        XCTAssertEqual(delta.sessionId, "sm3k9x2a")
        XCTAssertEqual(delta.messageId, "m41")
        XCTAssertEqual(delta.text, "Il livello 4 si apre da")
    }

    func testChatDeltaForTheFreeChatHasNoProject() throws {
        let frame = SessionFrame.decode(
            #"{"event":"chat.delta","data":{"project":null,"sessionId":"s1","messageId":"m1","text":"ok"}}"#
        )
        guard case .event(_, let data)? = frame else { return XCTFail("evento non letto") }
        let delta = try XCTUnwrap(ChatDelta(data: data))
        XCTAssertNil(delta.project)
    }

    func testChatDeltaWithoutATextIsNotADelta() {
        XCTAssertNil(ChatDelta(data: .object(["sessionId": .string("s1"), "messageId": .string("m1")])))
    }

    func testUnreadableFramesAreNil() {
        XCTAssertNil(SessionFrame.decode("not json"))
        XCTAssertNil(SessionFrame.decode("[1,2]"))
        // Né id né evento: non è un frame di questo protocollo.
        XCTAssertNil(SessionFrame.decode(#"{"hello":"world"}"#))
        XCTAssertNil(SessionFrame.decode(#"{"id":"uno","ok":true}"#))
    }

    func testUnknownEventsStillDecodeAsEvents() {
        // Un evento nuovo del desktop non è un errore: si ignora più in alto.
        guard case .event(let name, _)? = SessionFrame.decode(#"{"event":"futuro.cosa","data":{}}"#) else {
            return XCTFail("evento non letto")
        }
        XCTAssertEqual(name, "futuro.cosa")
    }
}

extension LinkJSON {
    /// Dal valore delle fixture (il tipo di test) a quello del modulo.
    init(fixture value: JSONValue) {
        switch value {
        case .null: self = .null
        case .bool(let v): self = .bool(v)
        case .number(let v): self = .number(v)
        case .string(let v): self = .string(v)
        case .array(let v): self = .array(v.map(LinkJSON.init(fixture:)))
        case .object(let v): self = .object(v.mapValues(LinkJSON.init(fixture:)))
        }
    }
}
