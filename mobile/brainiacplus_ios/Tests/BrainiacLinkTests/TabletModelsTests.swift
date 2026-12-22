import Foundation
import XCTest

@testable import BrainiacLink

final class TabletModelsTests: XCTestCase {
    private let big = TabletModel.all[0]
    private let small = TabletModel.all[1]

    func testEveryFileIsPinned() {
        XCTAssertEqual(Set(TabletModel.all.map(\.id)).count, TabletModel.all.count)
        let hex = CharacterSet(charactersIn: "0123456789abcdef")
        for model in TabletModel.all {
            XCTAssertEqual(model.revision.count, 40)
            XCTAssertTrue(CharacterSet(charactersIn: model.revision).isSubset(of: hex))
            XCTAssertEqual(Set(model.files.map(\.name)).count, model.files.count)
            for file in model.files {
                XCTAssertEqual(file.sha256.count, 64, file.name)
                XCTAssertTrue(CharacterSet(charactersIn: file.sha256).isSubset(of: hex))
                XCTAssertGreaterThan(file.bytes, 0)
                XCTAssertFalse(file.name.contains("/"))
                let url = model.url(of: file)
                XCTAssertEqual(url.scheme, "https")
                XCTAssertEqual(url.host, "huggingface.co")
                XCTAssertTrue(url.path.contains("/resolve/\(model.revision)/"))
            }
            // Quello che il motore e il tokenizer aprono.
            for name in ["config.json", "model.safetensors", "vocab.json", "merges.txt", "added_tokens.json"] {
                XCTAssertTrue(model.files.contains { $0.name == name }, name)
            }
        }
    }

    func testMemoryDecidesBeforeTheDownload() {
        // Senza il permesso di memoria in più iPadOS si ferma verso i 5 GB.
        let without = 5_000_000_000
        XCTAssertEqual(
            TabletModelFit.of(big, missing: big.bytes, memory: without, free: nil),
            .memory(needed: big.memoryNeeded, available: without))
        XCTAssertEqual(TabletModelFit.of(small, missing: small.bytes, memory: without, free: nil), .fits)
        XCTAssertEqual(TabletModelFit.of(big, missing: big.bytes, memory: 11_000_000_000, free: nil), .fits)
    }

    func testDiskKeepsAMargin() {
        let memory = 11_000_000_000
        let tight = big.bytes + TabletModelFit.diskMargin - 1
        XCTAssertEqual(
            TabletModelFit.of(big, missing: big.bytes, memory: memory, free: tight),
            .disk(needed: tight + 1, free: tight))
        XCTAssertEqual(TabletModelFit.of(big, missing: big.bytes, memory: memory, free: tight + 1), .fits)
        // Già scaricato: lo spazio libero non conta più.
        XCTAssertEqual(TabletModelFit.of(big, missing: 0, memory: memory, free: 0), .fits)
    }

    func testSentences() {
        XCTAssertEqual(TabletCopy.size(big), "4,3 GB")
        XCTAssertEqual(TabletCopy.progress(1_073_741_824, of: big), "1,0 GB di 4,3 GB")
        XCTAssertNil(TabletCopy.obstacle(.fits))
        XCTAssertEqual(
            TabletCopy.obstacle(.memory(needed: 6_442_450_944, available: 5_368_709_120)),
            "Vuole 6,0 GB di memoria e iPadOS ne lascia all'app 5,0 GB.")
        XCTAssertEqual(
            TabletCopy.obstacle(.disk(needed: 6_442_450_944, free: 1_073_741_824)),
            "Servono 6,0 GB liberi e ce ne sono 1,0 GB.")
        XCTAssertEqual(TabletCopy.speed(18.44), "18,4 token al secondo")
        XCTAssertNil(TabletCopy.speed(0))
        XCTAssertNil(TabletCopy.speed(.infinity))
    }

    func testBusyPhases() {
        XCTAssertTrue(TabletModelPhase.downloading(0).isBusy)
        XCTAssertTrue(TabletModelPhase.checking.isBusy)
        for phase in [TabletModelPhase.absent, .ready, .failed("x")] { XCTAssertFalse(phase.isBusy) }
    }
}
