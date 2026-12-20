import XCTest
@testable import BrainiacLink

final class PCMConverterTests: XCTestCase {
    private func int16s(_ data: Data) -> [Int16] {
        stride(from: 0, to: data.count, by: 2).map { i in
            Int16(bitPattern: UInt16(data[data.startIndex + i]) | UInt16(data[data.startIndex + i + 1]) << 8)
        }
    }

    func test48kHzBecomesOneThird() {
        var converter = PCMConverter(sourceRate: 48_000)
        let input = (0..<4800).map { Float(sin(Double($0) * 0.01)) * 0.5 }
        let data = converter.convert(input)
        XCTAssertEqual(data.count, 1600 * 2)
    }

    func test48kHzAveragesGroupsOfThree() {
        var converter = PCMConverter(sourceRate: 48_000)
        let out = converter.resample([0.0, 0.3, 0.6, 0.9, 0.9, 0.9])
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out[0], 0.3, accuracy: 1e-6)
        XCTAssertEqual(out[1], 0.9, accuracy: 1e-6)
    }

    func testOddBlocksCarryOverWithoutLosingSamples() {
        var converter = PCMConverter(sourceRate: 48_000)
        var total = 0
        // 7 blocchi da 1000 campioni = 7000 → 2333 in uscita, il resto aspetta.
        for _ in 0..<7 { total += converter.convert([Float](repeating: 0.1, count: 1000)).count / 2 }
        XCTAssertEqual(total, 2333)
    }

    func test44_1kHzKeepsTheRateWithoutDrift() {
        var converter = PCMConverter(sourceRate: 44_100)
        var total = 0
        // Un secondo in blocchi irregolari → 16000 campioni (± uno di resto).
        var remaining = 44_100
        let sizes = [512, 1024, 441, 4096, 1]
        var i = 0
        while remaining > 0 {
            let n = min(sizes[i % sizes.count], remaining)
            total += converter.convert([Float](repeating: 0.2, count: n)).count / 2
            remaining -= n
            i += 1
        }
        XCTAssertLessThanOrEqual(abs(total - 16_000), 1)
    }

    func testUpsamplingInterpolates() {
        var converter = PCMConverter(sourceRate: 8_000)
        let out = converter.resample([0, 1, 0])
        // posizioni 0, 0.5, 1, 1.5 → 0, 0.5, 1, 0.5
        XCTAssertEqual(out, [0, 0.5, 1, 0.5])
    }

    func testClipping() {
        let samples = int16s(PCMConverter.int16LittleEndian([2.0, -3.5, 1.0, -1.0, 0.5, .nan]))
        XCTAssertEqual(samples, [32767, -32767, 32767, -32767, 16384, 0])
    }

    func testLittleEndianByteOrder() {
        let data = PCMConverter.int16LittleEndian([1.0])
        XCTAssertEqual([UInt8](data), [0xFF, 0x7F])
    }

    func testSilenceStaysZero() {
        var converter = PCMConverter(sourceRate: 48_000)
        let data = converter.convert([Float](repeating: 0, count: 960))
        XCTAssertEqual(data.count, 640)
        XCTAssertTrue(data.allSatisfy { $0 == 0 })
    }

    func testMixToMono() {
        XCTAssertEqual(PCMConverter.mixToMono([[1, 0.5], [0, 0.5]]), [0.5, 0.5])
        XCTAssertEqual(PCMConverter.mixToMono([[0.25]]), [0.25])
        XCTAssertEqual(PCMConverter.mixToMono([]), [])
    }

    func testChunksAreTwentyMilliseconds() {
        var chunks = ChunkAccumulator()
        XCTAssertEqual(chunks.chunkSize, 640)
        XCTAssertTrue(chunks.append(Data(count: 600)).isEmpty)
        let out = chunks.append(Data(count: 1000))
        XCTAssertEqual(out.map(\.count), [640, 640])
        XCTAssertEqual(chunks.append(Data(count: 0)).count, 0)
        XCTAssertEqual(chunks.append(Data(count: 320)).map(\.count), [640])
    }
}
