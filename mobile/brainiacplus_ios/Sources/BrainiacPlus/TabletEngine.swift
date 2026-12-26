// NON VERIFICATO su un iPad vero: compila solo con l'SDK iOS.
#if canImport(UIKit)
import BrainiacLink
import Foundation
#if canImport(MLXLLM)
import MLX
import MLXLLM
import MLXLMCommon
#endif

/// Il modello dentro l'iPad: lo carica in memoria e lo fa rispondere con MLX,
/// la libreria di Apple. MLX arriva solo dal progetto Xcode (`project.yml`):
/// senza, `isBuilt` è falso e la sezione non compare.
actor TabletEngine {
    #if canImport(MLXLLM)
    static let isBuilt = true

    private var model: ModelContainer?
    private var session: ChatSession?

    /// [history] sono i messaggi già sullo schermo.
    func open(directory: URL, instructions: String, history: [QwenTokenizer.Turn]) async throws {
        #if targetEnvironment(simulator)
        // Il Simulatore non ha la GPU che serve a MLX: ci cadrebbe l'app.
        throw TabletEngineError.notHere
        #else
        if model == nil {
            Memory.cacheLimit = 64 << 20
            model = try await LLMModelFactory.shared.loadContainer(from: directory, using: QwenLoader())
        }
        restart(instructions: instructions, history: history)
        #endif
    }

    /// Una conversazione da capo, col modello già in memoria.
    func restart(instructions: String, history: [QwenTokenizer.Turn]) {
        guard let model else { return }
        session = ChatSession(
            model,
            instructions: instructions,
            history: history.map { $0.role == "user" ? .user($0.content) : .assistant($0.content) },
            // I valori che Qwen consiglia per Qwen3 senza ragionamento.
            generateParameters: GenerateParameters(
                maxTokens: 2048, maxKVSize: TabletModel.contextTokens, temperature: 0.7, topP: 0.8, topK: 20))
    }

    func close() {
        session = nil
        model = nil
        #if !targetEnvironment(simulator)
        Memory.clearCache()
        #endif
    }

    func reply(to text: String) throws -> AsyncThrowingStream<TabletReply, Error> {
        guard let session else { throw TabletEngineError.notOpen }
        let details = session.streamDetails(to: text)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await item in details {
                        switch item {
                        case .chunk(let chunk): continuation.yield(.text(chunk))
                        case .info(let info): continuation.yield(.speed(info.tokensPerSecond))
                        case .toolCall(let call):
                            let arguments = try JSONEncoder().encode(call.function.arguments)
                            continuation.yield(.call(
                                name: call.function.name,
                                arguments: try JSONDecoder().decode(LinkJSON.self, from: arguments)))
                        default: break
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    #else
    static let isBuilt = false

    func open(directory: URL, instructions: String, history: [QwenTokenizer.Turn]) async throws { throw TabletEngineError.notHere }
    func restart(instructions: String, history: [QwenTokenizer.Turn]) {}
    func close() {}
    func reply(to text: String) throws -> AsyncThrowingStream<TabletReply, Error> { throw TabletEngineError.notHere }
    #endif
}

enum TabletEngineError: LocalizedError {
    case notHere
    case notOpen

    var errorDescription: String? {
        switch self {
        case .notHere: return TabletCopy.notHere
        case .notOpen: return "Il modello non è in memoria. Riapri la chat."
        }
    }
}

#if canImport(MLXLLM)
private struct QwenLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        QwenForMLX(base: try QwenTokenizer(directory: directory))
    }
}

/// `QwenTokenizer` con l'aspetto che MLX si aspetta.
private struct QwenForMLX: MLXLMCommon.Tokenizer {
    let base: QwenTokenizer

    var bosToken: String? { nil }
    var eosToken: String? { "<|im_end|>" }
    var unknownToken: String? { nil }

    func encode(text: String, addSpecialTokens: Bool) -> [Int] { base.encode(text) }

    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        base.decode(tokenIds, skipControls: skipSpecialTokens)
    }

    func convertTokenToId(_ token: String) -> Int? { base.id(of: token) }
    func convertIdToToken(_ id: Int) -> String? { base.token(id) }

    func applyChatTemplate(
        messages: [[String: any Sendable]],
        tools: [[String: any Sendable]]?,
        additionalContext: [String: any Sendable]?
    ) throws -> [Int] {
        try base.encode(chat: messages.map {
            QwenTokenizer.Turn(role: $0["role"] as? String ?? "user", content: $0["content"] as? String ?? "")
        })
    }
}
#endif
#endif
