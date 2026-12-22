// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import AVFoundation
import BrainiacLink
import Foundation

/// Il microfono dell'iPhone, già nel formato del computer: pezzi da 20 ms
/// di PCM 16 kHz mono Int16 little-endian.
///
/// Non è un @MainActor apposta: il tap di AVAudioEngine gira sul thread
/// audio, e una closure isolata al main actor chiamata da lì farebbe
/// fermare l'app al controllo di isolamento di Swift 6. Lo stato condiviso
/// (convertitore, accumulatore, continuation) sta dietro un lock.
final class MicCapture: @unchecked Sendable {
    enum Failure: LocalizedError {
        case noInput
        case session(String)

        var errorDescription: String? {
            switch self {
            case .noInput:
                return "Non trovo un microfono su questo \(ThisDevice.name)."
            case .session(let detail):
                return "Non riesco ad aprire il microfono (\(detail)). Chiudi le altre app che lo usano e riprova."
            }
        }
    }

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var converter: PCMConverter?
    private var chunker = ChunkAccumulator()
    private var continuation: AsyncStream<Data>.Continuation?
    private var interruptionObserver: NSObjectProtocol?
    private var running = false

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    /// Apre il microfono. Lo stream finisce quando si chiama `stop()` o
    /// quando il sistema interrompe l'audio (una chiamata).
    func start() throws -> AsyncStream<Data> {
        stop()

        let session = AVAudioSession.sharedInstance()
        do {
            // .voiceChat: il profilo pensato per la voce (guadagno e filtri
            // da telefonata); .defaultToSpeaker: le risposte lette escono
            // dall'altoparlante, non dalla capsula dell'orecchio.
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker])
            try session.setActive(true)
        } catch {
            throw Failure.session(error.localizedDescription)
        }

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noInput }

        let (stream, continuation) = AsyncStream.makeStream(
            of: Data.self,
            bufferingPolicy: .bufferingNewest(50) // 1 s: oltre, meglio perdere che accumulare ritardo
        )
        lock.withLock {
            converter = PCMConverter(sourceRate: format.sampleRate)
            chunker.reset()
            self.continuation = continuation
        }

        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: makeTap())
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            finishStream()
            throw Failure.session(error.localizedDescription)
        }
        running = true

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: nil
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began {
                // Una chiamata si è presa il microfono: lo stream finisce e
                // chi trasmette lo dice («il microfono si è interrotto»).
                self?.finishStream()
            }
        }
        return stream
    }

    func stop() {
        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
            interruptionObserver = nil
        }
        if running {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            running = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        finishStream()
    }

    private func finishStream() {
        let continuation = lock.withLock { () -> AsyncStream<Data>.Continuation? in
            let current = self.continuation
            self.continuation = nil
            converter = nil
            return current
        }
        continuation?.finish()
    }

    private func makeTap() -> AVAudioNodeTapBlock {
        { [weak self] buffer, _ in
            self?.consume(buffer)
        }
    }

    /// Sul thread audio: Float32 → mono → 16 kHz Int16 → pezzi da 20 ms.
    private func consume(_ buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength)
        let channelCount = Int(buffer.format.channelCount)
        guard frames > 0, channelCount > 0 else { return }

        var channels: [[Float]] = []
        if buffer.format.isInterleaved {
            let interleaved = UnsafeBufferPointer(start: channelData[0], count: frames * channelCount)
            for c in 0..<channelCount {
                channels.append(stride(from: c, to: interleaved.count, by: channelCount).map { interleaved[$0] })
            }
        } else {
            for c in 0..<channelCount {
                channels.append(Array(UnsafeBufferPointer(start: channelData[c], count: frames)))
            }
        }
        let mono = PCMConverter.mixToMono(channels)

        let (chunks, continuation) = lock.withLock { () -> ([Data], AsyncStream<Data>.Continuation?) in
            guard var converter = self.converter, let continuation = self.continuation else { return ([], nil) }
            let bytes = converter.convert(mono)
            self.converter = converter
            return (chunker.append(bytes), continuation)
        }
        for chunk in chunks {
            continuation?.yield(chunk)
        }
    }
}
#endif
