import XCTest
@testable import BrainiacLink

final class ReconnectBackoffTests: XCTestCase {
    func testSequenceThenGivesUp() {
        var backoff = ReconnectBackoff()
        var delays: [TimeInterval] = []
        while let delay = backoff.next() { delays.append(delay) }
        XCTAssertEqual(delays, [1, 2, 4, 8, 16, 30, 30, 30])
        XCTAssertTrue(backoff.isExhausted)
        XCTAssertNil(backoff.next())
    }

    func testResetStartsOver() {
        var backoff = ReconnectBackoff()
        _ = backoff.next()
        _ = backoff.next()
        backoff.reset()
        XCTAssertEqual(backoff.next(), 1)
    }

    func testLongSequencesStayCapped() {
        XCTAssertEqual(ReconnectBackoff.delay(forAttempt: 40), 30)
        XCTAssertEqual(ReconnectBackoff.delay(forAttempt: 0), 1)
    }
}

final class ConversationLogTests: XCTestCase {
    func testKeepsTheLastFifty() {
        var log = ConversationLog()
        for i in 0..<60 { log.heard("frase \(i)") }
        XCTAssertEqual(log.entries.count, 50)
        XCTAssertEqual(log.entries.first?.text, "frase 10")
        XCTAssertEqual(log.entries.last?.text, "frase 59")
        // Gli id restano unici anche dopo aver buttato le più vecchie.
        XCTAssertEqual(Set(log.entries.map(\.id)).count, 50)
    }

    func testSpeakersAndBlankLines() {
        var log = ConversationLog()
        log.heard("che ore sono")
        log.reply("  ")
        log.reply("Sono le 12.")
        XCTAssertEqual(log.entries.map(\.speaker), [.heard, .reply])
        XCTAssertEqual(log.entries.map(\.text), ["che ore sono", "Sono le 12."])
    }
}

final class SavedLinkTests: XCTestCase {
    func testCodableRoundTripAndTokenStripping() throws {
        let saved = SavedLink(
            host: "100.101.102.103", port: 9465,
            candidates: [HostPort(host: "100.101.102.103", port: 9465)],
            deviceId: "7f3a9c1e", token: "secret", desktopName: "workstation",
            fingerprint: "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g"
        )
        let data = try JSONEncoder().encode(saved)
        let decoded = try JSONDecoder().decode(SavedLink.self, from: data)
        XCTAssertEqual(decoded, saved)
        XCTAssertEqual(decoded.fingerprint, "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g")
        XCTAssertNil(saved.withoutToken.token)
        XCTAssertEqual(saved.withoutToken.deviceId, "7f3a9c1e")
        // L'impronta non è un segreto: resta nella copia per UserDefaults.
        XCTAssertEqual(saved.withoutToken.fingerprint, "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g")
    }

    func testDecodesALinkSavedBeforeTLS() throws {
        // Il JSON che salvava l'app iPhone prima dell'impronta.
        let old = #"""
        {"host":"100.101.102.103","port":9465,
         "candidates":[{"host":"100.101.102.103","port":9465}],
         "deviceId":"7f3a9c1e","desktopName":"workstation"}
        """#
        var saved = try JSONDecoder().decode(SavedLink.self, from: Data(old.utf8))
        XCTAssertNil(saved.fingerprint)
        XCTAssertEqual(saved.deviceId, "7f3a9c1e")
        // Il token arriva dal Portachiavi: senza impronta non basta.
        saved.token = "secret"
        XCTAssertFalse(saved.canStream)
    }

    func testPairingByHandAdoptsTheSeenFingerprint() throws {
        // A mano: niente `fp`, fiducia al primo uso.
        let link = PairingLink(host: "192.168.1.20", port: 9465, invite: "ABCD2345", code: nil)
        var saved = SavedLink(link: link)
        XCTAssertNil(saved.fingerprint)
        saved.apply(
            Paired(deviceId: "7f3a9c1e", token: "secret", desktop: "workstation"),
            seenFingerprint: "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g"
        )
        XCTAssertEqual(saved.fingerprint, "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g")
        XCTAssertTrue(saved.canStream)
    }

    func testPairingByHandWithoutASeenCertificateCannotStream() {
        var saved = SavedLink(link: PairingLink(host: "h", port: 9465, invite: "ABCD2345", code: nil))
        saved.apply(Paired(deviceId: "7f3a9c1e", token: "secret", desktop: nil), seenFingerprint: nil)
        XCTAssertFalse(saved.canStream)
        saved.apply(Paired(deviceId: "7f3a9c1e", token: "secret", desktop: nil), seenFingerprint: "malformed")
        XCTAssertFalse(saved.canStream)
    }

    func testTheQRFingerprintWinsOverTheSeenOne() throws {
        let raw = try XCTUnwrap(try Fixtures.load("link_v2")["link"]?.string)
        var saved = SavedLink(link: try XCTUnwrap(PairingLink.parse(raw)))
        saved.apply(
            Paired(deviceId: "7f3a9c1e", token: "secret", desktop: nil),
            seenFingerprint: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        )
        XCTAssertEqual(saved.fingerprint, "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g")
    }

    func testANewLinkBringsItsOwnFingerprint() throws {
        let previous = SavedLink(
            host: "x", port: 1, candidates: [], deviceId: "7f3a9c1e", token: "old",
            fingerprint: "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        )
        let raw = try XCTUnwrap(try Fixtures.load("link_v2")["link"]?.string)
        let next = SavedLink(link: try XCTUnwrap(PairingLink.parse(raw)), previous: previous)
        XCTAssertEqual(next.fingerprint, "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g")
    }

    func testPreferMovesTheWorkingAddressFirst() {
        var saved = SavedLink(host: "a", port: 1, candidates: [
            HostPort(host: "a", port: 1), HostPort(host: "b", port: 2),
        ])
        saved.prefer(HostPort(host: "b", port: 2))
        XCTAssertEqual(saved.addresses.map(\.host), ["b", "a"])
    }

    /// Dopo un collegamento riuscito dalla tailnet, `prefer` la mette per
    /// prima: a casa col computer spento il motivo nominava lei e mandava a
    /// cercare Tailscale e il QR. Se nessuno risponde si nomina il primo
    /// indirizzo di casa.
    func testUnansweredNamesTheFirstHomeAddress() {
        let home = HostPort(host: "192.168.0.103", port: 9465)
        let tailnet = HostPort(host: "100.75.199.14", port: 9465)
        var saved = SavedLink(host: home.host, port: home.port, candidates: [home, tailnet])
        saved.prefer(tailnet)
        XCTAssertEqual(saved.addresses, [tailnet, home])

        XCTAssertEqual(unansweredAddress(in: saved.addresses), home)
        XCTAssertEqual(
            LinkCopy.unreachable(unansweredAddress(in: saved.addresses) ?? saved.addresses[0]),
            LinkCopy.unreachable(home)
        )
        // Solo la tailnet: si nomina lei. Niente indirizzi: niente.
        XCTAssertEqual(unansweredAddress(in: [tailnet]), tailnet)
        XCTAssertNil(unansweredAddress(in: []))
    }

    func testRepairKeepsTheDeviceId() throws {
        let previous = SavedLink(host: "x", port: 1, candidates: [], deviceId: "7f3a9c1e", token: "old")
        let link = try XCTUnwrap(PairingLink.parse("brainiacplus://pair?v=2&host=h&port=9465&invite=ABCD2345"))
        let next = SavedLink(link: link, previous: previous)
        XCTAssertEqual(next.deviceId, "7f3a9c1e")
        XCTAssertNil(next.token)
        // La richiesta di appaiamento porta quell'id: il desktop rinnova, non duplica.
        let message = try XCTUnwrap(try Fixtures.load("repair_request")["message"])
        let request = PairRequest(invite: link.invite!, device: "iPhone di Genna", deviceId: next.deviceId)
        XCTAssertEqual(try JSONValue.parse(LinkEncoding.encode(request)), message)
    }
}

final class FingerprintTests: XCTestCase {
    /// SHA-256 noto → la sua impronta (lo stesso vettore del desktop).
    private let digest: [UInt8] = FingerprintTests.hex("5a1ec3cc942cd4707964afd88d2970a4cb5642889448c26bcb5121c39f15bbe8")
    private let expected = "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g"

    func testEncodeKnownVector() {
        XCTAssertEqual(Fingerprint.encode(digest: digest), expected)
        XCTAssertEqual(Fingerprint.encode(digest: digest).count, Fingerprint.length)
        XCTAssertEqual(Fingerprint.validated(expected), expected)
    }

    func testMatches() {
        XCTAssertTrue(Fingerprint.matches(digest: digest, expected: expected))
        var other = digest
        other[31] ^= 0x01
        XCTAssertFalse(Fingerprint.matches(digest: other, expected: expected))
        XCTAssertFalse(Fingerprint.matches(digest: digest, expected: String(expected.dropLast())))
        XCTAssertFalse(Fingerprint.matches(digest: digest, expected: ""))
        XCTAssertFalse(Fingerprint.matches(digest: [], expected: expected))
        XCTAssertFalse(Fingerprint.matches(digest: Array(digest.prefix(20)), expected: expected))
    }

    private static func hex(_ text: String) -> [UInt8] {
        var bytes: [UInt8] = []
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            bytes.append(UInt8(text[index..<next], radix: 16)!)
            index = next
        }
        return bytes
    }
}

final class LinkCopyTests: XCTestCase {
    /// Il QR porta ogni indirizzo, quello di casa per primo: per la tailnet
    /// Tailscale serve solo fuori casa, e chi è a casa deve sapere cosa
    /// serve fuori. Col punto d'incontro, fuori casa non serve Tailscale.
    func testUnreachableNamesTheRightCause() {
        let tailnet = LinkCopy.unreachable(HostPort(host: "100.101.102.103", port: 9465))
        XCTAssertTrue(tailnet.hasPrefix("Non riesco a raggiungere 100.101.102.103:9465, l'indirizzo Tailscale"))
        XCTAssertTrue(tailnet.contains("«Fuori casa»"))
        let home = LinkCopy.unreachable(HostPort(host: "192.168.1.20", port: 9465))
        XCTAssertTrue(home.hasPrefix("Non riesco a raggiungere 192.168.1.20:9465. Sul computer controlla"))
        XCTAssertTrue(home.contains("«Rete locale»"))
        let relay = LinkCopy.unreachable(HostPort(host: "192.168.1.20", port: 9465), viaRelay: true)
        XCTAssertTrue(relay.contains("punto d'incontro"))
        XCTAssertFalse(relay.contains("Tailscale"))
    }

    func testRelayStatusReasons() {
        XCTAssertEqual(RelayStatus.reason(for: 503), LinkCopy.relayHostOffline)
        XCTAssertEqual(RelayStatus.reason(for: 429), LinkCopy.relayBusy)
        XCTAssertEqual(RelayStatus.reason(for: 404), LinkCopy.relayWrongRoom)
        XCTAssertNil(RelayStatus.reason(for: 500))
    }

    func testSpeechTiming() {
        XCTAssertEqual(SpeechTiming.estimate(""), 0.8, accuracy: 1e-9)
        XCTAssertEqual(SpeechTiming.estimate("  ciao  "), 0.8 + 4 * 0.075, accuracy: 1e-9)
        XCTAssertEqual(SpeechTiming.estimate(String(repeating: "a", count: 10_000)), 90, accuracy: 1e-9)
    }
}
