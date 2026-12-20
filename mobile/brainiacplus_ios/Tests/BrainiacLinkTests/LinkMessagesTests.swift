import XCTest
@testable import BrainiacLink

final class LinkMessagesTests: XCTestCase {
    /// Ogni fixture su disco è letta da un test di questo modulo, o è dichiarata
    /// solo-Dart col suo motivo: una fixture nuova senza test fa fallire qui.
    func testEveryFixtureIsCovered() throws {
        let onDisk = try Fixtures.allOnDisk()
        let sources = try Fixtures.swiftTestSources()
        for name in onDisk where Fixtures.dartOnly[name] == nil {
            XCTAssertTrue(sources.contains("\"\(name)\""), "fixture \(name) non è letta da nessun test Swift")
        }
        for name in Fixtures.dartOnly.keys {
            XCTAssertTrue(onDisk.contains(name), "\(name) è dichiarata solo-Dart ma non esiste su disco")
        }
    }

    func testContextFixtureIsReadable() throws {
        let context = try Fixtures.load("context")
        XCTAssertEqual(context["invite"]?["code"]?.string, "ABCD2345")
        guard case .array(let devices)? = context["devices"] else {
            return XCTFail("devices mancante")
        }
        XCTAssertEqual(devices.count, 2)
    }

    // MARK: richieste: codificare dai campi dà esattamente il messaggio

    func testPairRequestFixturesEncodeIdentically() throws {
        for name in ["pair_request", "repair_request", "pair_expired_invite"] {
            let message = try XCTUnwrap(try Fixtures.load(name)["message"], name)
            let request = PairRequest(
                invite: try XCTUnwrap(message["invite"]?.string),
                device: try XCTUnwrap(message["device"]?.string),
                platform: try XCTUnwrap(message["platform"]?.string),
                deviceId: message["deviceId"]?.string
            )
            XCTAssertEqual(try JSONValue.parse(LinkEncoding.encode(request)), message, name)
        }
    }

    func testFirstPairOmitsDeviceId() throws {
        let text = try LinkEncoding.encode(PairRequest(invite: "ABCD2345", device: "iPhone"))
        XCTAssertNil(try JSONValue.parse(text)["deviceId"])
        XCTAssertEqual(try JSONValue.parse(text)["platform"]?.string, "ios")
    }

    func testStreamRequestFixturesEncodeIdentically() throws {
        for name in ["stream_request", "stream_unknown_device"] {
            let message = try XCTUnwrap(try Fixtures.load(name)["message"], name)
            let request = StreamRequest(
                deviceId: try XCTUnwrap(message["deviceId"]?.string),
                token: try XCTUnwrap(message["token"]?.string),
                device: try XCTUnwrap(message["device"]?.string)
            )
            XCTAssertEqual(try JSONValue.parse(LinkEncoding.encode(request)), message, name)
        }
    }

    func testLinkWithOnlyALegacyCodeNeverStreams() throws {
        // Il PC rifiuta ogni handshake v1 (wrongCode): un appaiamento vecchio
        // non apre la porta, e il telefono chiede un QR nuovo.
        let saved = SavedLink(
            host: "h", port: 9465, candidates: [], legacyCode: "WXYZ6789",
            fingerprint: "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g"
        )
        XCTAssertFalse(saved.canStream)
        XCTAssertNil(try saved.streamHandshake(deviceName: "iPhone"))
    }

    func testSavedLinkPicksV2WhenItHasAToken() throws {
        let message = try XCTUnwrap(try Fixtures.load("stream_request")["message"])
        let saved = SavedLink(
            host: "100.101.102.103", port: 9465, candidates: [],
            deviceId: "7f3a9c1e",
            token: "IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo",
            legacyCode: "WXYZ6789",
            fingerprint: "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g"
        )
        let text = try XCTUnwrap(try saved.streamHandshake(deviceName: "iPhone di Genna"))
        XCTAssertEqual(try JSONValue.parse(text), message)
    }

    func testAV1QRCannotStreamWithoutAFingerprint() throws {
        // Un QR v1 non porta l'impronta: il suo codice da solo non basta.
        let raw = try XCTUnwrap(try Fixtures.load("link_v1")["link"]?.string)
        let saved = SavedLink(link: try XCTUnwrap(PairingLink.parse(raw)))
        XCTAssertNil(saved.fingerprint)
        XCTAssertFalse(saved.canStream)
        XCTAssertNil(try saved.streamHandshake(deviceName: "iPhone"))
    }

    func testCredentialsWithoutFingerprintDoNotStream() throws {
        let saved = SavedLink(
            host: "h", port: 9465, candidates: [],
            deviceId: "7f3a9c1e", token: "IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo"
        )
        XCTAssertFalse(saved.canStream)
        XCTAssertNil(try saved.streamHandshake(deviceName: "iPhone"))
        // Un'impronta malformata vale come assente.
        var malformed = saved
        malformed.fingerprint = "not-a-fingerprint"
        XCTAssertFalse(malformed.canStream)
    }

    func testSavedLinkFromV2WaitsForPairing() throws {
        let raw = try XCTUnwrap(try Fixtures.load("link_v2")["link"]?.string)
        let saved = SavedLink(link: try XCTUnwrap(PairingLink.parse(raw)))
        XCTAssertEqual(saved.fingerprint, "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g")
        XCTAssertFalse(saved.canStream)
        XCTAssertNil(try saved.streamHandshake(deviceName: "iPhone"))
    }

    // MARK: risposte

    func testPairedReplyDecodes() throws {
        let message = try XCTUnwrap(try Fixtures.load("paired_reply")["message"])
        let reply = HandshakeReply.decode(message.jsonText)
        XCTAssertEqual(reply, .paired(Paired(
            deviceId: "7f3a9c1e",
            token: "IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo",
            desktop: "workstation"
        )))

        guard case .paired(let paired)? = reply else { return }
        var saved = SavedLink(
            host: "h", port: 9465, candidates: [], legacyCode: "WXYZ6789",
            fingerprint: "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g"
        )
        saved.apply(paired)
        XCTAssertEqual(saved.deviceId, "7f3a9c1e")
        XCTAssertNil(saved.legacyCode)
        XCTAssertEqual(saved.desktopName, "workstation")
        XCTAssertTrue(saved.canStream)
    }

    func testRefusalReplyDecodesAndForgetsTheToken() throws {
        let message = try XCTUnwrap(try Fixtures.load("refusal_reply")["message"])
        guard case .refused(let refused)? = HandshakeReply.decode(message.jsonText) else {
            return XCTFail("rifiuto non letto")
        }
        XCTAssertEqual(refused.refusal, .unknownDevice)
        // Il motivo si mostra così com'è: il desktop l'ha già scritto per una persona.
        XCTAssertEqual(refused.reason, message["reason"]?.string)
        XCTAssertEqual(refused.afterwards, .forgetCredentials)

        var saved = SavedLink(
            host: "h", port: 9465, candidates: [], deviceId: "7f3a9c1e", token: "t",
            fingerprint: "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g"
        )
        XCTAssertTrue(saved.canStream)
        saved.forgetCredentials()
        XCTAssertFalse(saved.canStream)
        // L'identità del computer resta, come l'indirizzo.
        XCTAssertEqual(saved.fingerprint, "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g")
    }

    func testAcceptedReply() {
        XCTAssertEqual(HandshakeReply.decode(#"{"ok":true}"#), .accepted)
    }

    func testEveryRefusalNameIsKnown() {
        let names = ["notPaired", "wrongCode", "wrongFormat", "malformed", "alreadyStreaming",
                     "inviteInvalid", "unknownDevice", "notListening", "sessionLimit"]
        XCTAssertEqual(Refusal.allCases.map(\.rawValue).sorted(), names.sorted())
        for name in names {
            let reply = HandshakeReply.decode(#"{"ok":false,"refusal":"\#(name)"}"#)
            guard case .refused(let refused)? = reply else { return XCTFail(name) }
            XCTAssertEqual(refused.refusal?.rawValue, name)
            // Senza reason dal desktop, il telefono dice comunque qualcosa.
            XCTAssertFalse(refused.reason.isEmpty, name)
        }
        XCTAssertEqual(Refusal.alreadyStreaming.afterwards, .retryLater)
        XCTAssertEqual(Refusal.notListening.afterwards, .retryLater)
        XCTAssertEqual(Refusal.inviteInvalid.afterwards, .stop)
        // Troppe sessioni aperte: si libera da sola quando un'altra si chiude.
        XCTAssertEqual(Refusal.sessionLimit.afterwards, .retryLater)
    }

    func testUnknownRefusalStops() {
        guard case .refused(let refused)? = HandshakeReply.decode(#"{"ok":false,"refusal":"futureThing","reason":"No."}"#) else {
            return XCTFail()
        }
        XCTAssertNil(refused.refusal)
        XCTAssertEqual(refused.reason, "No.")
        XCTAssertEqual(refused.afterwards, .stop)
    }

    func testMalformedRepliesAreNil() {
        XCTAssertNil(HandshakeReply.decode("not json"))
        XCTAssertNil(HandshakeReply.decode(#"{"ok":true,"type":"paired","deviceId":"x"}"#))
    }

    func testEventsDecode() {
        XCTAssertEqual(LinkEvent.decode(#"{"type":"state","value":"listening"}"#), .state("listening"))
        XCTAssertEqual(LinkEvent.decode(#"{"type":"heard","text":"che ore sono"}"#), .heard("che ore sono"))
        XCTAssertEqual(LinkEvent.decode(#"{"type":"reply","text":"Sono le 12."}"#), .reply("Sono le 12."))
        XCTAssertNil(LinkEvent.decode(#"{"type":"mystery"}"#))
        XCTAssertNil(LinkEvent.decode("{"))
        XCTAssertEqual(describeCoreState("listening"), "In ascolto")
        XCTAssertEqual(describeCoreState(nil), "Collegato")
    }
}
