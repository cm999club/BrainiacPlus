// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import AVFoundation
import Foundation

/// Legge ad alta voce le risposte del computer, in italiano.
///
/// Chi chiama passa un `onFinish`: il microfono resta zitto mentre l'iPhone
/// parla, altrimenti il computer sentirebbe la sua stessa risposta e le
/// risponderebbe.
@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var pending: [ObjectIdentifier: @MainActor () -> Void] = [:]

    override init() {
        super.init()
        synthesizer.delegate = self
        // Usa la sessione audio dell'app (.playAndRecord, altoparlante):
        // la stessa del microfono, così la voce esce dall'altoparlante.
        synthesizer.usesApplicationAudioSession = true
    }

    func speak(_ text: String, onFinish: @escaping @MainActor () -> Void) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            onFinish()
            return
        }
        // Una risposta nuova interrompe la vecchia: conta l'ultima.
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.voice = AVSpeechSynthesisVoice(language: "it-IT")
        pending[ObjectIdentifier(utterance)] = onFinish
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        let callbacks = pending.values
        pending.removeAll()
        callbacks.forEach { $0() }
    }

    private func finished(_ id: ObjectIdentifier) {
        pending.removeValue(forKey: id)?()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id) }
    }
}
#endif
