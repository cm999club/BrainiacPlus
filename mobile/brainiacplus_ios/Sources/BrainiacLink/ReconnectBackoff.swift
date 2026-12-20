import Foundation

/// Quanto aspettare prima di riprovare: 1, 2, 4, 8, 16, poi 30 secondi,
/// al massimo `maxAttempts` volte. Poi si smette e si dice perché: un
/// telefono che riprova all'infinito consuma batteria per un computer spento.
public struct ReconnectBackoff: Equatable, Sendable {
    public let maxAttempts: Int
    public let cap: TimeInterval
    public private(set) var attempts = 0

    public init(maxAttempts: Int = 8, cap: TimeInterval = 30) {
        self.maxAttempts = maxAttempts
        self.cap = cap
    }

    /// L'attesa prima del tentativo numero `attempt` (da 0).
    public static func delay(forAttempt attempt: Int, cap: TimeInterval = 30) -> TimeInterval {
        guard attempt >= 0 else { return 1 }
        // 2^5 = 32 supera già il tetto: niente potenze enormi.
        return min(pow(2, Double(min(attempt, 5))), cap)
    }

    /// La prossima attesa, o nil quando i tentativi sono finiti.
    public mutating func next() -> TimeInterval? {
        guard attempts < maxAttempts else { return nil }
        defer { attempts += 1 }
        return ReconnectBackoff.delay(forAttempt: attempts, cap: cap)
    }

    public var isExhausted: Bool { attempts >= maxAttempts }

    /// Da chiamare quando il collegamento torna su.
    public mutating func reset() { attempts = 0 }
}
