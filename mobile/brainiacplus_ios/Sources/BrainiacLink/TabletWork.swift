import Foundation

/// Quello che arriva mentre il modello dell'iPad risponde.
public enum TabletReply: Equatable, Sendable {
    case text(String)
    /// Un comando chiesto dal modello, con gli argomenti com'erano.
    case call(name: String, arguments: LinkJSON)
    /// Token al secondo, alla fine.
    case speed(Double)
}

/// Un lavoro in un progetto dell'iPad: il modello risponde, chiede comandi,
/// ne legge l'esito e va avanti finché non chiede più niente.
public enum TabletWork {
    public enum Event: Equatable, Sendable {
        case text(String)
        case speed(Double)
        /// Un comando eseguito, con la riga da mostrare.
        case step(label: String, changes: Bool, ok: Bool)
        /// Il modello continuava a chiedere comandi e l'app l'ha fermato.
        case tooLong
    }

    /// Le volte che il modello può rispondere per una sola richiesta: un
    /// modello piccolo a volte gira in tondo.
    public static let rounds = 12

    /// [ask] manda un messaggio al modello, [script] esegue un programmino,
    /// [tell] riceve quello che succede.
    /// Fermarsi è compito di chi ha avviato il lavoro: si guarda prima di
    /// ogni comando, così dopo «Ferma» non si scrive più niente.
    public static func run(
        _ text: String, in space: TabletWorkspace,
        isolation: isolated (any Actor)? = #isolation,
        script: (String) async -> TabletCommand.Outcome = { _ in .init(text: "Qui JavaScript non c'è.", ok: false) },
        ask: (String) async throws -> AsyncThrowingStream<TabletReply, any Error>,
        tell: (Event) -> Void
    ) async throws {
        var message = text
        for _ in 0..<rounds {
            var calls: [(name: String, arguments: LinkJSON)] = []
            for try await piece in try await ask(message) {
                switch piece {
                case .text(let chunk): tell(.text(chunk))
                case .speed(let value): tell(.speed(value))
                case .call(let name, let arguments): calls.append((name, arguments))
                }
            }
            if calls.isEmpty { return }
            var outcomes: [TabletCommand.Outcome] = []
            for call in calls {
                try Task.checkCancellation()
                if let command = TabletCommand(name: call.name, arguments: call.arguments) {
                    let outcome: TabletCommand.Outcome
                    if case .script(let code) = command {
                        outcome = await script(code)
                    } else {
                        outcome = command.run(in: space)
                    }
                    tell(.step(label: command.label, changes: command.changes, ok: outcome.ok))
                    outcomes.append(outcome)
                } else {
                    outcomes.append(TabletCommand.misread(call.name))
                }
            }
            message = TabletCommand.reply(outcomes)
        }
        tell(.tooLong)
    }
}
