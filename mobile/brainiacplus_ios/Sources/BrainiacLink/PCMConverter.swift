import Foundation

/// Converte il microfono (Float32 mono, a qualunque frequenza) nel solo
/// formato che il desktop accetta: PCM 16 kHz mono, Int16 little-endian.
///
/// A blocchi e con stato: i campioni avanzati e la posizione frazionaria
/// passano da un buffer al successivo, così a 44,1 kHz non ci sono scatti
/// né deriva fra un blocco e l'altro.
///
/// - Scendendo (48 kHz, 44,1 kHz): ogni campione d'uscita è la media dei
///   campioni d'ingresso che copre — un filtro a scatola, quanto basta per
///   la voce e per non ripiegare il fruscio acuto dentro la banda.
/// - Salendo (8 kHz): interpolazione lineare.
public struct PCMConverter: Sendable {
    public let sourceRate: Double
    public let targetRate: Double

    /// Campioni d'ingresso per campione d'uscita.
    private let step: Double
    /// Posizione (frazionaria) del prossimo campione d'uscita in `pending`.
    private var position: Double = 0
    /// Ingresso non ancora consumato.
    private var pending: [Float] = []

    public init(sourceRate: Double, targetRate: Double = Double(LinkProtocol.sampleRate)) {
        precondition(sourceRate > 0 && targetRate > 0, "frequenze positive")
        self.sourceRate = sourceRate
        self.targetRate = targetRate
        self.step = sourceRate / targetRate
    }

    /// Converte un blocco; restituisce i byte pronti da spedire (può essere
    /// vuoto se il blocco è più corto di un campione d'uscita).
    public mutating func convert(_ samples: [Float]) -> Data {
        PCMConverter.int16LittleEndian(resample(samples))
    }

    /// Solo il ricampionamento, in Float (comodo nei test).
    public mutating func resample(_ samples: [Float]) -> [Float] {
        pending.append(contentsOf: samples)
        var out: [Float] = []
        out.reserveCapacity(Int(Double(pending.count) / step) + 1)

        if step >= 1 {
            while position + step <= Double(pending.count) + 1e-9 {
                let lo = Int(position)
                let hi = min(max(Int(position + step + 1e-9), lo + 1), pending.count)
                var sum: Float = 0
                for i in lo..<hi { sum += pending[i] }
                out.append(sum / Float(hi - lo))
                position += step
            }
        } else {
            while Int(position) + 1 < pending.count {
                let lo = Int(position)
                let frac = Float(position - Double(lo))
                out.append(pending[lo] + (pending[lo + 1] - pending[lo]) * frac)
                position += step
            }
        }

        // Butta ciò che è già consumato, tieni il resto per il prossimo blocco.
        let consumed = min(Int(position), pending.count)
        if consumed > 0 {
            pending.removeFirst(consumed)
            position -= Double(consumed)
        }
        return out
    }

    /// Dimentica il resto in sospeso (per esempio a ogni nuova trasmissione).
    public mutating func reset() {
        pending.removeAll()
        position = 0
    }

    /// Float in [-1, 1] → Int16 little-endian, tagliato a ±32767. NaN → 0.
    public static func int16LittleEndian(_ samples: [Float]) -> Data {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            let clipped = sample.isNaN ? 0 : max(-1, min(1, sample))
            let value = Int16((clipped * 32767).rounded())
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }

    /// Media dei canali in un solo canale (l'ingresso dell'iPhone di solito
    /// è già mono, ma un accessorio può essere stereo).
    public static func mixToMono(_ channels: [[Float]]) -> [Float] {
        guard let first = channels.first else { return [] }
        guard channels.count > 1 else { return first }
        let count = channels.map(\.count).min() ?? 0
        var mono = [Float](repeating: 0, count: count)
        for channel in channels {
            for i in 0..<count { mono[i] += channel[i] }
        }
        let scale = 1 / Float(channels.count)
        for i in 0..<count { mono[i] *= scale }
        return mono
    }
}

/// Raccoglie i byte convertiti in pezzi di durata fissa (20 ms = 640 byte a
/// 16 kHz Int16): il desktop ragiona a frame da 20 ms, e pacchetti regolari
/// tengono basso il ritardo.
public struct ChunkAccumulator: Sendable {
    public let chunkSize: Int
    private var buffer = Data()

    public init(chunkSize: Int = LinkProtocol.sampleRate / 50 * 2) {
        precondition(chunkSize > 0)
        self.chunkSize = chunkSize
    }

    public mutating func append(_ data: Data) -> [Data] {
        buffer.append(data)
        var chunks: [Data] = []
        while buffer.count >= chunkSize {
            chunks.append(Data(buffer.prefix(chunkSize)))
            buffer = Data(buffer.dropFirst(chunkSize))
        }
        return chunks
    }

    public mutating func reset() { buffer = Data() }
}
