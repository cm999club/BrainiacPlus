import XCTest
@testable import BrainiacLink

/// `models.get` letto dalla fixture del desktop, e le richieste che partono.
final class ModelsReadsTests: XCTestCase {
    private func fixture() throws -> LinkJSON {
        let value = try Fixtures.load("session_models_get")
        return try JSONDecoder().decode(LinkJSON.self, from: JSONEncoder().encode(value))
    }

    private func state() throws -> PhoneModelsState {
        PhoneModelsState.parse(try XCTUnwrap(fixture()["message"]?["result"]))
    }

    func testFixtureParsesAsTheFixtureSays() throws {
        let expect = try XCTUnwrap(fixture()["expect"])
        func names(_ key: String) -> [String]? { expect[key]?.array?.compactMap(\.string) }
        let state = try state()

        XCTAssertTrue(state.canManage)
        XCTAssertEqual(state.engines.map(\.id), names("engineIds"))
        XCTAssertEqual(state.engines.first(where: \.inUse)?.id, expect["inUse"]?.string)
        XCTAssertEqual(state.models.map(\.name), names("modelNames"))
        XCTAssertEqual(state.models.filter(\.canDelete).map(\.name), names("deletable"))
        XCTAssertEqual(state.toDownload.map(\.name), names("toDownload"))
        XCTAssertEqual(state.engines[0].models.first(where: \.loaded)?.id, "normale")
        XCTAssertNotNil(state.ollamaBlocked)
        XCTAssertFalse(state.isMoving)
        XCTAssertTrue(state.canUseAsReserve)
    }

    func testAnEmptyAnswerIsReadOnlyAndNotAnEmptyList() {
        let state = PhoneModelsState.parse(.object([:]))
        XCTAssertFalse(state.canManage)
        XCTAssertFalse(state.ollamaRead)
        XCTAssertTrue(state.engines.isEmpty)
        XCTAssertFalse(state.canUseAsReserve)
        XCTAssertNil(ModelsCopy.machine(state))
    }

    func testDownloadMovesAndMeasures() throws {
        let raw: LinkJSON = .object(["download": .object([
            "model": .string("qwen3:8b"), "done": .number(25), "total": .number(100),
            "line": .string("25 %"), "canCancel": .bool(true),
        ])])
        let state = PhoneModelsState.parse(raw)
        XCTAssertTrue(state.isMoving)
        XCTAssertEqual(try XCTUnwrap(state.download?.fraction), 0.25, accuracy: 0.001)

        let unknown = PhoneModelDownload(model: "x", done: 10, total: nil, line: "", canCancel: false)
        XCTAssertNil(unknown.fraction)
        let over = PhoneModelDownload(model: "x", done: 10, total: 5, line: "", canCancel: false)
        XCTAssertEqual(over.fraction, 1)
    }

    func testEveryActionNamesItsMethodAndParams() {
        let cases: [(PhoneModelAction, String, [String: LinkJSON])] = [
            (.download("a:1"), "models.download", ["model": .string("a:1")]),
            (.cancelDownload("a:1"), "models.cancelDownload", ["model": .string("a:1")]),
            (.load("a:1"), "models.load", ["model": .string("a:1")]),
            (.unload("a:1"), "models.unload", ["model": .string("a:1")]),
            (.delete("a:1"), "models.delete", ["model": .string("a:1")]),
            (.use("a:1", .reserve), "models.use", ["model": .string("a:1"), "role": .string("reserve")]),
            (.startEngine("ds4"), "engine.start", ["engine": .string("ds4")]),
            (.stopEngine("ds4"), "engine.stop", ["engine": .string("ds4")]),
            (.chooseModel(engine: "llamacpp", model: "turbo"), "engine.model",
             ["engine": .string("llamacpp"), "model": .string("turbo")]),
            (.useEngine("ollama"), "engine.use", ["engine": .string("ollama")]),
        ]
        for (action, method, params) in cases {
            XCTAssertEqual(action.method, method)
            XCTAssertEqual(action.params(), params, "senza conferma non parte `force`")
            XCTAssertEqual(action.params(force: true)["force"], .bool(true))
        }
    }

    func testOnlyWorkInProgressAsksToConfirm() {
        XCTAssertEqual(
            PhoneModelAnswer.from(SessionError(code: "working", reason: "Sta lavorando")),
            .needsConfirm("Sta lavorando")
        )
        XCTAssertEqual(PhoneModelAnswer.from(SessionError(code: "gpu", reason: "Piena")), .refused("Piena"))
    }

    func testSizesAndDetailsReadInItalian() throws {
        XCTAssertEqual(ModelsCopy.size(5_368_709_120), "5,0 GB")
        XCTAssertEqual(ModelsCopy.size(1_073_741_823), "1024 MB")
        XCTAssertEqual(ModelsCopy.size(536_870_912), "512 MB")
        let state = try state()
        XCTAssertEqual(ModelsCopy.details(state.models[0]), "5,0 GB · 8.2B · Q4_K_M · 40k di contesto")
        XCTAssertEqual(ModelsCopy.abilities(state.models[1]), ["vede le immagini"])
        XCTAssertEqual(ModelsCopy.engineLine(state.engines[0]), "Acceso · Normale")
        XCTAssertEqual(
            ModelsCopy.machine(state),
            "Scheda grafica: 24,2 GB usati su 31,9 GB · Disco libero: 100,0 GB"
        )
    }

    func testTheDeviceSaysItsOwnName() {
        XCTAssertEqual(ThisDevice.name(machine: "iPad16,3"), "iPad")
        XCTAssertEqual(ThisDevice.name(machine: "iPhone17,1"), "iPhone")
        XCTAssertEqual(ThisDevice.name(machine: ""), "iPhone")
    }
}
