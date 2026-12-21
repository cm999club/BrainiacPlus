import XCTest
@testable import BrainiacLink

final class PairingLinkTests: XCTestCase {
    func testLinkFixturesMatchTheirExpectation() throws {
        for name in ["link_v1", "link_v2", "link_v2_relay"] {
            let fixture = try Fixtures.load(name)
            let raw = try XCTUnwrap(fixture["link"]?.string, name)
            let expect = try XCTUnwrap(fixture["expect"], name)
            let link = try XCTUnwrap(PairingLink.parse(raw), "\(name) non letto")

            XCTAssertEqual(link.host, expect["host"]?.string, name)
            XCTAssertEqual(link.port, expect["port"]?.int, name)
            XCTAssertEqual(link.invite, expect["invite"]?.string, name)
            XCTAssertEqual(expect["invite"]?.isNull ?? true, link.invite == nil, name)
            XCTAssertEqual(link.code, expect["code"]?.string, name)
            XCTAssertEqual(expect["code"]?.isNull ?? true, link.code == nil, name)
            XCTAssertEqual(link.alternates, expect["alternates"]?.stringArray, name)
            XCTAssertEqual(link.fingerprint, expect["fingerprint"]?.string, name)
            XCTAssertEqual(expect["fingerprint"]?.isNull ?? true, link.fingerprint == nil, name)
        }
    }

    func testV2CandidatesPutThePrimaryFirst() throws {
        let raw = try XCTUnwrap(try Fixtures.load("link_v2")["link"]?.string)
        let link = try XCTUnwrap(PairingLink.parse(raw))
        XCTAssertFalse(link.isLegacy)
        XCTAssertEqual(link.candidates, [
            HostPort(host: "100.101.102.103", port: 9465),
            HostPort(host: "192.168.1.20", port: 9465),
        ])
    }

    func testRelayLinkCarriesTheMeetingPointLast() throws {
        let fixture = try Fixtures.load("link_v2_relay")
        let raw = try XCTUnwrap(fixture["link"]?.string)
        let expect = try XCTUnwrap(fixture["expect"])
        let link = try XCTUnwrap(PairingLink.parse(raw))
        XCTAssertEqual(link.relay?.base, expect["relayBase"]?.string)
        XCTAssertEqual(link.relay?.room, expect["relayRoom"]?.string)
        XCTAssertEqual(link.candidates.map(\.description), expect["candidates"]?.stringArray)
        XCTAssertEqual(
            link.relay?.connectURL?.absoluteString,
            "wss://relay.example.workers.dev/v1/rooms/Q2l0dGFkaW5hbnphMTIzNA/connect"
        )
    }

    func testRelayWithoutFingerprintIsNotACandidate() throws {
        let raw = "brainiacplus://pair?v=2&host=192.168.1.20&port=9465&invite=ABCD2345"
            + "&relay=https%3A%2F%2Frelay.example.workers.dev&room=Q2l0dGFkaW5hbnphMTIzNA"
        let link = try XCTUnwrap(PairingLink.parse(raw))
        XCTAssertNotNil(link.relay)
        XCTAssertEqual(link.candidates, [HostPort(host: "192.168.1.20", port: 9465)])
    }

    func testMarkersInAlternatesAreSkipped() throws {
        let raw = "brainiacplus://pair?v=2&host=192.168.1.20&port=9465&invite=ABCD2345"
            + "&fp=Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-g"
            + "&alt=relay.brainiac.invalid%3A1&alt=direct.brainiac.invalid%3A1"
        let link = try XCTUnwrap(PairingLink.parse(raw))
        XCTAssertEqual(link.candidates, [HostPort(host: "192.168.1.20", port: 9465)])
    }

    func testRelayEndpointRefusesWhatIsNotAMeetingPoint() {
        let room = "Q2l0dGFkaW5hbnphMTIzNA"
        XCTAssertNotNil(RelayEndpoint(base: "https://relay.example.workers.dev/", room: room))
        XCTAssertEqual(RelayEndpoint(base: "https://relay.example.workers.dev/", room: room)?.base,
                       "https://relay.example.workers.dev")
        XCTAssertNotNil(RelayEndpoint(base: "http://127.0.0.1:8787", room: room))
        XCTAssertNil(RelayEndpoint(base: "http://relay.example.workers.dev", room: room))
        XCTAssertNil(RelayEndpoint(base: "https://user:pw@relay.example.workers.dev", room: room))
        XCTAssertNil(RelayEndpoint(base: "https://relay.example.workers.dev?x=1", room: room))
        XCTAssertNil(RelayEndpoint(base: "https://relay.example.workers.dev#x", room: room))
        XCTAssertNil(RelayEndpoint(base: "ftp://relay.example.workers.dev", room: room))
        XCTAssertNil(RelayEndpoint(base: "https://relay.example.workers.dev", room: "corta"))
        XCTAssertNil(RelayEndpoint(base: "https://relay.example.workers.dev", room: "Q2l0dGFkaW5hbnphMTIz/A"))
        XCTAssertNil(RelayEndpoint(base: nil, room: room))
    }

    func testSavedLinkKeepsTheRelayAndNeverPrefersIt() throws {
        let raw = try XCTUnwrap(try Fixtures.load("link_v2_relay")["link"]?.string)
        let link = try XCTUnwrap(PairingLink.parse(raw))
        var saved = SavedLink(link: link)
        XCTAssertEqual(saved.relay, link.relay)
        saved.prefer(relayMarker)
        XCTAssertEqual(saved.addresses.last, relayMarker)
        XCTAssertEqual(unansweredAddress(in: [relayMarker]), relayMarker)
        XCTAssertEqual(unansweredAddress(in: saved.addresses), HostPort(host: "192.168.1.20", port: 9465))

        let data = try JSONEncoder().encode(saved)
        let back = try JSONDecoder().decode(SavedLink.self, from: data)
        XCTAssertEqual(back, saved)
    }

    func testOldSavedLinkWithoutRelayStillReads() throws {
        let json = #"{"host":"192.168.1.20","port":9465,"candidates":[{"host":"192.168.1.20","port":9465}]}"#
        let saved = try JSONDecoder().decode(SavedLink.self, from: Data(json.utf8))
        XCTAssertNil(saved.relay)
    }

    func testWithRelayAddsOrRemovesTheMeetingPoint() throws {
        let raw = try XCTUnwrap(try Fixtures.load("link_v2")["link"]?.string)
        var saved = SavedLink(link: try XCTUnwrap(PairingLink.parse(raw)))
        let endpoint = try XCTUnwrap(RelayEndpoint(base: "https://relay.example.workers.dev", room: "Q2l0dGFkaW5hbnphMTIzNA"))
        // Senza credenziali non cambia niente.
        XCTAssertNil(saved.withRelay(endpoint).relay)
        saved.apply(Paired(deviceId: "7f3a9c1e", token: "t0k3n", desktop: "PC"))
        let withRelay = saved.withRelay(endpoint)
        XCTAssertEqual(withRelay.relay, endpoint)
        XCTAssertEqual(withRelay.addresses.last, relayMarker)
        XCTAssertEqual(withRelay.withRelay(endpoint).addresses.filter { $0 == relayMarker }.count, 1)
        let without = withRelay.withRelay(nil)
        XCTAssertNil(without.relay)
        XCTAssertFalse(without.addresses.contains(relayMarker))
    }

    func testUnreachableReasonPrefersWhatTheRelaySaid() {
        let home = HostPort(host: "192.168.1.20", port: 9465)
        XCTAssertEqual(unreachableReason(in: [home, relayMarker], relayRefusal: 503), LinkCopy.relayHostOffline)
        XCTAssertEqual(
            unreachableReason(in: [home, relayMarker], relayRefusal: nil),
            LinkCopy.unreachable(home, viaRelay: true)
        )
        // Un no del relay non conta se il relay non era fra le strade.
        XCTAssertEqual(unreachableReason(in: [home], relayRefusal: 503), LinkCopy.unreachable(home))
        XCTAssertNil(unreachableReason(in: [], relayRefusal: nil))
        XCTAssertEqual(relayMarker.towardPhrase, "al punto d'incontro")
        XCTAssertEqual(home.towardPhrase, "a 192.168.1.20:9465")
    }

    func testV1IsLegacy() throws {
        let raw = try XCTUnwrap(try Fixtures.load("link_v1")["link"]?.string)
        let link = try XCTUnwrap(PairingLink.parse(raw))
        XCTAssertTrue(link.isLegacy)
        XCTAssertEqual(link.candidates, [HostPort(host: "192.168.1.20", port: 9465)])
    }

    func testLegacySchemeIsStillRead() throws {
        // Un computer non aggiornato scrive ancora brainiacmic://.
        let link = try XCTUnwrap(PairingLink.parse("brainiacmic://pair?v=2&host=h&port=9465&invite=ABCD2345"))
        XCTAssertEqual(link.invite, "ABCD2345")
        XCTAssertNil(PairingLink.parse("brainiac://pair?v=2&host=h&port=9465&invite=ABCD2345"))
    }

    func testCodesAreNormalized() throws {
        let link = try XCTUnwrap(PairingLink.parse("brainiacplus://pair?v=2&host=h&port=9465&invite=abcd-2345"))
        XCTAssertEqual(link.invite, "ABCD2345")
        let legacy = try XCTUnwrap(PairingLink.parse("brainiacplus://pair?host=h&port=9465&code=wx%20yz-67%2089"))
        XCTAssertEqual(legacy.code, "WXYZ6789")
        XCTAssertEqual(normalizePairingCode(" ab-cd 23_45 "), "ABCD2345")
    }

    func testAlternatesSkipMalformedAndDuplicates() throws {
        let link = try XCTUnwrap(PairingLink.parse(
            "brainiacplus://pair?v=2&host=100.101.102.103&port=9465&invite=ABCD2345"
                + "&alt=100.101.102.103:9465&alt=nonsense&alt=1.2.3.4:x&alt=192.168.1.20:9465"
                + "&alt=192.168.1.20%3A9465&alt=%5Bfe80%3A%3A1%5D%3A9465"
        ))
        XCTAssertEqual(link.candidates.map(\.description), [
            "100.101.102.103:9465",
            "192.168.1.20:9465",
            "[fe80::1]:9465",
        ])
    }

    func testRejectsIncompleteOrForeignLinks() {
        XCTAssertNil(PairingLink.parse(""))
        XCTAssertNil(PairingLink.parse("https://example.com/pair?host=h&port=1&invite=A"))
        XCTAssertNil(PairingLink.parse("brainiacplus://pair?port=9465&invite=ABCD2345"))
        XCTAssertNil(PairingLink.parse("brainiacplus://pair?host=h&invite=ABCD2345"))
        XCTAssertNil(PairingLink.parse("brainiacplus://pair?host=h&port=70000&invite=ABCD2345"))
        XCTAssertNil(PairingLink.parse("brainiacplus://pair?host=h&port=9465"))
        XCTAssertNil(PairingLink.parse("brainiacplus://pair?host=h&port=9465&invite=---"))
    }

    /// Un link v2 col solo host (e gli alternativi) scelti dal test, ogni
    /// valore codificato per intero come farebbe una pagina che lo prepara.
    private func link(host: String, alternates: [String] = []) -> String {
        func encoded(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
        }
        return "brainiacplus://pair?v=2&host=\(encoded(host))&port=9465&invite=ABCD2345"
            + alternates.map { "&alt=\(encoded($0))" }.joined()
    }

    // Il telefono mette l'host in `wss://host:porta`, e un URL legge
    // «casa@altro» come l'utente «casa» sul computer «altro»: la conferma
    // mostrava l'indirizzo di casa e il collegamento andava all'altro. Con
    // «/», «#» o «?» l'host diventa «altro» sulla porta 443. Come Android.
    func testHostThatIsNotABareAddressIsNotAPairingLink() {
        for host in [
            "192.168.0.103@10.6.6.6",
            "192.168.0.103" + String(repeating: " ", count: 40) + "@10.6.6.6",
            "10.6.6.6/192.168.0.103",
            "10.6.6.6#192.168.0.103",
            "10.6.6.6?192.168.0.103",
            "192.168.0.103:9465",
            "[::1]",
            "::1]@10.6.6.6:[",
            "fe80::1%en0",
            "1::2::3",
            "1:2:3:4:5:6:7:8:9",
            "12345::1",
            "-workstation",
            "workstation-",
        ] {
            XCTAssertNil(PairingLink.parse(link(host: host)), host)
        }
    }

    // Il risolutore legge «192.168.1.010» alla maniera di inet_aton: «010»
    // è ottale, cioè 8. La conferma mostrava il proprio computer
    // (192.168.1.10) e l'invito andava al 192.168.1.8. Come Android.
    func testHostTheResolverReadsAsAnotherIPv4IsNotAPairingLink() throws {
        for host in [
            "192.168.1.010",
            "127.0.0.010",
            "192.168.001.10",
            "0x7f.1",
            "127.1",
            "2130706433",
            "0xc0a8010a",
            "0XC0.0XA8.0X1.0XA",
            "192.168.1.256",
            "1.2.3.4.5",
            "::ffff:192.168.1.010",
        ] {
            XCTAssertNil(PairingLink.parse(link(host: host)), host)
        }
        let parsed = try XCTUnwrap(PairingLink.parse(link(
            host: "192.168.0.103",
            alternates: ["192.168.0.010:9465", "100.75.199.14:9465"]
        )))
        XCTAssertEqual(parsed.candidates.map(\.host), ["192.168.0.103", "100.75.199.14"])
    }

    func testRealAddressesStay() throws {
        for host in [
            "192.168.0.153",
            "100.75.199.14",
            "workstation.tail1234.ts.net",
            "h",
            "fd7a:115c:a1e0::1",
            "::1",
            "1:2:3:4:5:6:7:8",
            "::ffff:192.168.1.20",
            "0.0.0.0",
            "10.0.0.1",
            "255.255.255.255",
            "host-10",
            "0x7f.local",
        ] {
            XCTAssertEqual(PairingLink.parse(link(host: host))?.host, host, host)
        }
    }

    func testAlternateThatIsNotABareAddressIsNotACandidate() throws {
        let parsed = try XCTUnwrap(PairingLink.parse(link(
            host: "192.168.0.103",
            alternates: [
                "192.168.0.103@10.6.6.6:9465",
                "[::1@10.6.6.6]:9465",
                "10.6.6.6#x:9465",
                "100.75.199.14:9465",
                "[fd7a:115c:a1e0::1]:9465",
            ]
        )))
        XCTAssertEqual(parsed.candidates.map(\.host), [
            "192.168.0.103",
            "100.75.199.14",
            "fd7a:115c:a1e0::1",
        ])
    }

    func testHostPortParsing() {
        XCTAssertEqual(HostPort.parse("192.168.1.20:9465"), HostPort(host: "192.168.1.20", port: 9465))
        XCTAssertEqual(HostPort.parse(" workstation ", defaultPort: 9465), HostPort(host: "workstation", port: 9465))
        XCTAssertNil(HostPort.parse("workstation"))
        XCTAssertEqual(HostPort.parse("[::1]:9465"), HostPort(host: "::1", port: 9465))
        XCTAssertNil(HostPort.parse("::1"))
        XCTAssertNil(HostPort.parse("h:0"))
        XCTAssertNil(HostPort.parse(":9465"))
        XCTAssertEqual(HostPort(host: "10.0.0.2", port: 9465).webSocketURL?.absoluteString, "wss://10.0.0.2:9465")
        XCTAssertEqual(HostPort(host: "::1", port: 9465).webSocketURL?.absoluteString, "wss://[::1]:9465")
    }

    func testMalformedFingerprintCountsAsAbsent() throws {
        let base = "brainiacplus://pair?v=2&host=h&port=9465&invite=ABCD2345"
        for bad in [
            "", "short",
            "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-",     // 42
            "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu-gA",   // 44
            "Wh7DzJQs1HB5ZK%2BYjSlwpMtWQoiUSMJry1Ehw58Vu-g",  // '+' base64 standard
            "Wh7DzJQs1HB5ZK_YjSlwpMtWQoiUSMJry1Ehw58Vu%3D",   // padding
        ] {
            let link = try XCTUnwrap(PairingLink.parse("\(base)&fp=\(bad)"), bad)
            XCTAssertNil(link.fingerprint, bad)
        }
        XCTAssertNil(try XCTUnwrap(PairingLink.parse(base)).fingerprint)
        XCTAssertNil(PairingLink(host: "h", port: 1, invite: "A", code: nil, fingerprint: "x").fingerprint)
    }

    func testTailnetAddresses() {
        XCTAssertTrue(isTailnetAddress("100.101.102.103"))
        XCTAssertTrue(isTailnetAddress("100.64.0.1"))
        XCTAssertTrue(isTailnetAddress("100.127.255.255"))
        XCTAssertFalse(isTailnetAddress("100.128.0.1"))
        XCTAssertFalse(isTailnetAddress("192.168.1.20"))
        XCTAssertFalse(isTailnetAddress("100.64.x.1"))
        XCTAssertFalse(isTailnetAddress("workstation"))
    }
}
