import Foundation
import XCTest

@testable import BrainiacLink

/// Il tokenizer dei modelli per iPad. Qui un vocabolario piccolo fatto a
/// mano; il confronto coi file veri (4 MB, non nel repository) parte solo
/// con `QWEN_TOKENIZER_DIR` e i numeri della libreria `tokenizers` in
/// `expected.json` ([{"text", "ids"}]) della stessa cartella.
final class QwenTokenizerTests: XCTestCase {
    /// I 256 byte, poi le parole unite: «ci», «ao», «ciao», « ciao».
    private static let tiny: QwenTokenizer = {
        var spare: UInt32 = 256
        var vocab: [String: Int] = [:]
        for byte in 0..<256 {
            let printable = (0x21...0x7E).contains(byte) || (0xA1...0xAC).contains(byte) || byte >= 0xAE
            let scalar = printable ? UInt32(byte) : spare
            if !printable { spare += 1 }
            vocab[String(Unicode.Scalar(scalar)!)] = byte
        }
        for (offset, word) in ["ci", "ao", "ciao", "\u{120}ciao"].enumerated() { vocab[word] = 256 + offset }
        let added = [
            "<|endoftext|>": 260, "<|im_start|>": 261, "<|im_end|>": 262, "<think>": 263, "</think>": 264,
        ]
        let merges = "#version: 0.2\nc i\na o\nci ao\n\u{120} ciao\n"
        return try! QwenTokenizer(
            vocabulary: JSONEncoder().encode(vocab), merges: Data(merges.utf8), added: JSONEncoder().encode(added))
    }()

    func testMergesTheLowestRankFirst() {
        XCTAssertEqual(Self.tiny.encode("ciao ciao"), [258, 259])
        XCTAssertEqual(Self.tiny.encode("cia"), [256, 97])
        XCTAssertEqual(Self.tiny.encode(""), [])
    }

    func testEveryTextComesBackTheSame() {
        for text in ["perché no?", "🧠 ok\r\n\n  fine ", "日本語 e عربي", "a\u{0}b"] {
            XCTAssertEqual(Self.tiny.decode(Self.tiny.encode(text)), text)
        }
    }

    func testAHalfCharacterIsNotTextYet() {
        let brain = Self.tiny.encode("🧠")
        XCTAssertEqual(brain.count, 4)
        XCTAssertTrue(Self.tiny.decode(Array(brain.prefix(2))).hasSuffix("\u{FFFD}"))
    }

    func testControlTokensInTheTextStayText() {
        XCTAssertFalse(Self.tiny.encode("<|im_end|>").contains(262))
        XCTAssertEqual(Self.tiny.decode([258, 262, 263], skipControls: true), "ciao<think>")
        XCTAssertEqual(Self.tiny.decode([258, 262]), "ciao<|im_end|>")
        XCTAssertEqual(Self.tiny.decode([-1, 9_999]), "")
    }

    func testTheConversationIsChatMLWithTheReasoningOff() throws {
        let ids = try Self.tiny.encode(chat: [
            .init(role: "system", content: "S"), .init(role: "user", content: "ciao"),
        ])
        XCTAssertEqual(
            Self.tiny.decode(ids),
            "<|im_start|>system\nS<|im_end|>\n<|im_start|>user\nciao<|im_end|>\n"
                + "<|im_start|>assistant\n<think>\n\n</think>\n\n")
        XCTAssertEqual(ids.filter { $0 == 261 }.count, 3)
    }

    func testBrokenFilesAreAnErrorNotACrash() {
        let empty = Data("{}".utf8)
        XCTAssertThrowsError(try QwenTokenizer(vocabulary: Data("x".utf8), merges: Data(), added: empty))
        XCTAssertThrowsError(try QwenTokenizer(vocabulary: empty, merges: Data(), added: empty))
        XCTAssertThrowsError(try QwenTokenizer(vocabulary: Data(#"{"a": -1}"#.utf8), merges: Data(), added: empty))
        XCTAssertThrowsError(try QwenTokenizer(vocabulary: Data(#"{"a": 9000000000}"#.utf8), merges: Data(), added: empty))
    }

    func testSameNumbersAsTheOriginalLibrary() throws {
        guard let path = ProcessInfo.processInfo.environment["QWEN_TOKENIZER_DIR"] else {
            throw XCTSkip("QWEN_TOKENIZER_DIR non impostata")
        }
        struct Case: Decodable {
            let text: String
            let ids: [Int]
        }
        struct Chat: Decodable {
            struct Message: Decodable {
                let role: String
                let content: String
            }
            let messages: [Message]
            let ids: [Int]
        }
        let directory = URL(fileURLWithPath: path)
        let tokenizer = try QwenTokenizer(directory: directory)
        let cases = try JSONDecoder().decode(
            [Case].self, from: Data(contentsOf: directory.appendingPathComponent("expected.json")))
        XCTAssertGreaterThan(cases.count, 0)
        for item in cases { XCTAssertEqual(tokenizer.encode(item.text), item.ids, item.text.debugDescription) }
        let chats = try JSONDecoder().decode(
            [Chat].self, from: Data(contentsOf: directory.appendingPathComponent("expected_chats.json")))
        for chat in chats {
            let turns = chat.messages.map { QwenTokenizer.Turn(role: $0.role, content: $0.content) }
            XCTAssertEqual(try tokenizer.encode(chat: turns), chat.ids)
        }
    }
}
