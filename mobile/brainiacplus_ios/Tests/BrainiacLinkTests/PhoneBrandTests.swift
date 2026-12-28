import XCTest

@testable import BrainiacLink

final class PhoneBrandTests: XCTestCase {
    private func fixture(_ name: String) throws -> LinkJSON {
        let value = try Fixtures.load(name)
        return try JSONDecoder().decode(LinkJSON.self, from: JSONEncoder().encode(value))
    }

    private func brand() throws -> (PhoneBrand, LinkJSON) {
        let file = try fixture("session_project_brand")
        return (PhoneBrand.parse(try XCTUnwrap(file["message"]?["result"])), try XCTUnwrap(file["expect"]))
    }

    func testBrandFixtureParsesAsTheFixtureSays() throws {
        let (brand, expected) = try brand()
        XCTAssertEqual(brand.identity?.name, expected["name"]?.string)
        XCTAssertEqual(brand.rev, expected["rev"]?.string)
        XCTAssertEqual(brand.canEdit, expected["canEdit"]?.bool)
        XCTAssertEqual(brand.contrast, expected["contrast"]?.string)
        XCTAssertEqual(brand.applied, expected["applied"]?.string)
        XCTAssertEqual(brand.logos.files.first { $0.main }?.path, expected["mainLogo"]?.string)
        XCTAssertEqual(brand.logos.count, expected["logos"]?.int)
        XCTAssertEqual(brand.graphics.count, expected["graphics"]?.int)
        XCTAssertEqual(brand.graphics.files.count, expected["graphicsHere"]?.int)
    }

    func testOnlyTheTouchedFieldsLeave() throws {
        let file = try fixture("session_project_brand_set")
        let edit = try XCTUnwrap(file["edit"])
        let before = try XCTUnwrap(brand().0.identity)
        var now = before
        now.name = try XCTUnwrap(edit["name"]?.string)
        now.tagline = try XCTUnwrap(edit["tagline"]?.string)
        now.primary = try XCTUnwrap(edit["primary"]?.string)
        now.secondary = edit["secondary"]?.string
        now.accent = edit["accent"]?.string
        now.schemes = try XCTUnwrap(edit["schemes"]?.string)
        now.background?.dark = try XCTUnwrap(edit["backgroundDark"]?.string)
        now.fontDisplay = edit["fonts"]?["display"]?.string
        now.fontBody = edit["fonts"]?["body"]?.string
        now.fontMono = edit["fonts"]?["mono"]?.string

        let changes = PhoneBrandEdit.changes(from: before, to: now)
        XCTAssertEqual(LinkJSON.object(changes), file["params"]?["set"])
        XCTAssertEqual(PhoneBrandEdit.changes(from: before, to: before), [:])
        XCTAssertEqual(PhoneBrandEdit.merged(changes, on: before), now)
    }

    func testAChangeMadeOnTheComputerStays() throws {
        let before = try XCTUnwrap(brand().0.identity)
        var mine = before
        mine.name = "Dal telefono"
        mine.text?.light = "#222222"
        var theirs = before
        theirs.tagline = "Dal computer"
        theirs.text?.dark = "#EEEEEE"
        let joined = PhoneBrandEdit.merged(PhoneBrandEdit.changes(from: before, to: mine), on: theirs)
        XCTAssertEqual(joined.name, "Dal telefono")
        XCTAssertEqual(joined.tagline, "Dal computer")
        XCTAssertEqual(joined.text, PhoneIdentityPairItem(light: "#222222", dark: "#EEEEEE"))
    }

    func testSpacesAroundATextAreNotAChange() throws {
        let before = try XCTUnwrap(brand().0.identity)
        var now = before
        now.name += " "
        now.fontMono = "  "
        XCTAssertEqual(PhoneBrandEdit.changes(from: before, to: now), [:])
        now.name = "  "
        XCTAssertFalse(PhoneBrandEdit.valid(now))
        now.name = String(repeating: "a", count: PhoneBrandEdit.maxName + 1)
        XCTAssertFalse(PhoneBrandEdit.valid(now))
        XCTAssertTrue(PhoneBrandEdit.valid(before))
    }

    func testAColourIsSixHexDigits() {
        XCTAssertEqual(PhoneBrandEdit.hex(" f97316 "), "#F97316")
        XCTAssertEqual(PhoneBrandEdit.hex("#14b8a6"), "#14B8A6")
        for bad in ["", "#", "#fff", "#12345G", "rosso", "#1234567", "+12345"] {
            XCTAssertNil(PhoneBrandEdit.hex(bad), bad)
        }
    }

    func testTheInkIsTheOneThatReadsBetter() {
        XCTAssertEqual(PhoneBrandEdit.ink(on: "#FFFFFF"), "#000000")
        XCTAssertEqual(PhoneBrandEdit.ink(on: "#0B0B12"), "#FFFFFF")
        XCTAssertEqual(PhoneBrandEdit.ink(on: "#F97316"), "#000000")
        XCTAssertEqual(PhoneBrandEdit.ink(on: "#7C3AED"), "#FFFFFF")
    }

    func testAnUnreadableFileOrAnOldComputerCannotBeEdited() {
        let broken = PhoneBrand.parse(.object([
            "identity": .null, "rev": .string(""), "unreadable": .bool(true), "canEdit": .bool(true),
        ]))
        XCTAssertFalse(broken.canEdit)
        let old = PhoneBrand.older(.object([
            "identity": .object(["name": .string("Rete"), "primary": .string("#112233")]),
        ]))
        XCTAssertEqual(old.identity?.name, "Rete")
        XCTAssertFalse(old.canEdit)
        XCTAssertFalse(old.complete)
    }

    func testMissingImageIsNil() {
        XCTAssertNil(SessionResults.brandImage(from: .object(["image": .null, "tooLarge": .bool(true)])))
    }
}
