// NON VERIFICATO su un iPad vero: compila solo con l'SDK iOS.
#if canImport(UIKit)
import BrainiacLink
import Foundation
import Observation

/// Un comando eseguito dal modello in un progetto dell'iPad.
struct TabletStep: Identifiable, Equatable {
    let id = UUID()
    let label: String
    let changes: Bool
    let ok: Bool
}

/// La conversazione col modello dell'iPad, da sola o in un progetto dell'iPad.
/// Sta solo in memoria: chiudendo l'app si ricomincia. Un modello alla volta.
@MainActor
@Observable
final class TabletChat {
    let store = TabletModelStore()
    let projects = TabletProjectStore()

    private(set) var model: TabletModel?
    /// Il progetto dell'iPad in cui lavora, se ce n'è uno.
    private(set) var project: TabletProject?
    /// I comandi eseguiti per ogni risposta.
    private(set) var steps: [String: [TabletStep]] = [:]
    private(set) var messages: [PhoneChatMessage] = []
    private(set) var opening = false
    private(set) var ready = false
    private(set) var running = false
    private(set) var failure: String?
    private(set) var speed: Double?

    @ObservationIgnored private let engine = TabletEngine()
    @ObservationIgnored private let scripts = TabletScriptRunner()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var loading: Task<Void, Never>?
    /// Scritto prima che il modello fosse in memoria: parte appena c'è.
    @ObservationIgnored private var queued: String?

    /// Carica il modello, se non c'è già, e riprende la conversazione. Una
    /// chiusura ancora in corso si aspetta: due modelli insieme non ci
    /// stanno in memoria.
    func open(_ wanted: TabletModel, in project: TabletProject? = nil) {
        #if DEBUG
        if demo { return }
        #endif
        let same = model == wanted && self.project?.id == project?.id
        guard !(same && (ready || opening)) else { return }
        stop()
        if !same {
            messages = []
            steps = [:]
        }
        model = wanted
        self.project = project
        opening = true
        ready = false
        failure = nil
        let previous = loading
        let last = work
        loading = Task {
            await previous?.value
            await last?.value
            opening = true
            defer { opening = false }
            do {
                try await engine.open(
                    directory: TabletModelFiles.directory(wanted), instructions: instructions, history: turns)
                ready = true
                if let text = queued {
                    queued = nil
                    send(text)
                }
            } catch {
                await engine.close()
                failure = error.localizedDescription
            }
        }
    }

    /// Chiede qualcosa da un'altra pagina: carica il modello, e la domanda
    /// parte appena è pronto.
    func ask(_ text: String, _ wanted: TabletModel, in project: TabletProject? = nil) {
        if ready, model == wanted, self.project?.id == project?.id { return send(text) }
        queued = text
        open(wanted, in: project)
    }

    /// Libera la memoria. I messaggi restano finché l'app è aperta.
    func close() {
        #if DEBUG
        if demo { return }
        #endif
        stop()
        queued = nil
        ready = false
        opening = false
        let last = work
        let previous = loading
        loading = Task {
            await previous?.value
            await last?.value
            ready = false
            await engine.close()
            store.readMemory()
        }
    }

    func send(_ text: String) {
        guard ready, !running, let cleaned = ChatCompose.cleaned(text) else { return }
        messages.append(PhoneChatMessage(id: UUID().uuidString, role: "user", content: cleaned))
        let answer = PhoneChatMessage(id: UUID().uuidString, role: "assistant", content: "")
        messages.append(answer)
        running = true
        failure = nil
        speed = nil
        work = Task {
            var content = ""
            do {
                if let project {
                    // Dopo un comando la frase nuova comincia a capo.
                    var paused = false
                    try await TabletWork.run(cleaned, in: project.space, script: { code in
                        await scripts.run(code, in: project.space)
                    }) { message in
                        try await engine.reply(to: message)
                    } tell: { event in
                        switch event {
                        case .text(let chunk):
                            let start = content.isEmpty || !paused ? "" : "\n\n"
                            content += start + chunk
                            paused = false
                            replace(answer.withContent(content))
                        case .speed(let value): speed = value
                        case .step(let label, let changes, let ok):
                            paused = true
                            steps[answer.id, default: []].append(TabletStep(label: label, changes: changes, ok: ok))
                        case .tooLong: failure = TabletCopy.tooLong
                        }
                    }
                } else {
                    for try await item in try await engine.reply(to: cleaned) {
                        switch item {
                        case .text(let chunk):
                            content += chunk
                            replace(answer.withContent(content))
                        case .speed(let value): speed = value
                        case .call: break
                        }
                    }
                }
            } catch is CancellationError {
                // Fermato dalla persona: resta quello che c'è.
            } catch {
                failure = error.localizedDescription
            }
            if content.isEmpty, steps[answer.id] == nil { messages.removeAll { $0.id == answer.id } }
            running = false
        }
    }

    func stop() { work?.cancel() }

    func restart() async {
        stop()
        await work?.value
        messages = []
        steps = [:]
        speed = nil
        failure = nil
        await engine.restart(instructions: instructions, history: [])
    }

    private var instructions: String {
        project.map { TabletCopy.instructions(project: $0.name) } ?? TabletCopy.instructions
    }

    private var turns: [QwenTokenizer.Turn] {
        messages.filter { !$0.content.isEmpty }.map { QwenTokenizer.Turn(role: $0.role, content: $0.content) }
    }

    private func replace(_ message: PhoneChatMessage) {
        guard let index = messages.lastIndex(where: { $0.id == message.id }) else { return }
        messages[index] = message
    }

    #if DEBUG
    @ObservationIgnored private var demo = false

    func showDemo(
        _ model: TabletModel, messages: [PhoneChatMessage], project: TabletProject? = nil,
        steps: [String: [TabletStep]] = [:]
    ) {
        demo = true
        self.project = project
        self.steps = steps
        self.model = model
        self.messages = messages
        ready = true
        speed = 18.4
    }
    #endif
}
#endif
