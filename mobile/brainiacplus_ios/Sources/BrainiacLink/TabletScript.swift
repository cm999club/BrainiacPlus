import Foundation

/// Un programmino JavaScript scritto dal modello dell'iPad per lavorare sui
/// file di testo del progetto: contare, ordinare, cambiare in blocco.
///
/// Gira nel motore di Safari, in un lavoratore senza pagina e senza rete, che
/// si può fermare. Riceve i testi in `files` e li restituisce: chi scrive sul
/// disco è l'app, con [TabletWorkspace].
public enum TabletScript {
    /// Quanto può durare.
    public static let seconds = 10.0
    /// Quanto testo del progetto riceve in tutto.
    public static let biggestInput = 8_000_000

    /// Quello che torna dal lavoratore.
    public struct Result: Decodable, Equatable, Sendable {
        public let ok: Bool
        public let output: String
        public let files: [String: String]?

        public init(ok: Bool, output: String, files: [String: String]?) {
            self.ok = ok
            self.output = output
            self.files = files
        }
    }

    /// Scrive i file cambiati e racconta com'è andata. Un programma che si è
    /// rotto non cambia niente, e nemmeno uno che ha toccato un percorso che
    /// non può.
    public static func apply(
        _ result: Result, to space: TabletWorkspace, given: [String: String]
    ) -> TabletCommand.Outcome {
        let output = shortened(result.output)
        guard result.ok, let files = result.files else {
            return TabletCommand.Outcome(text: output.isEmpty ? "Il programma si è fermato." : output, ok: false)
        }
        let changed = files.filter { given[$0.key] != $0.value }.sorted { $0.key < $1.key }
        do {
            for (path, _) in changed { try space.check(path) }
            for (path, text) in changed { try space.write(path, text) }
        } catch {
            return TabletCommand.Outcome(text: error.localizedDescription, ok: false)
        }
        let written = changed.isEmpty ? "" : "Scritti: \(changed.map(\.key).joined(separator: ", "))."
        let told = [output, written].filter { !$0.isEmpty }.joined(separator: "\n")
        return TabletCommand.Outcome(text: told.isEmpty ? "Fatto, senza niente da mostrare." : told, ok: true)
    }

    static func shortened(_ text: String) -> String {
        text.count > TabletWorkspace.letters ? text.prefix(TabletWorkspace.letters) + "…" : text
    }

    /// La pagina vuota che ospita il lavoratore. La politica dei contenuti
    /// chiude la rete anche a lui.
    public static let page = """
        <!doctype html>
        <meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy"
          content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval' blob:; worker-src blob:">
        <script>
        const work = async ({ data }) => {
          const lines = [];
          const show = value => typeof value === 'string' ? value : JSON.stringify(value) ?? String(value);
          const print = (...values) => { lines.push(values.map(show).join(' ').slice(0, 2000)); lines.splice(400); };
          console.log = print;
          const answer = { ok: true, output: '', files: data.files };
          try {
            const Program = Object.getPrototypeOf(async () => {}).constructor;
            const value = await new Program('files', 'print', data.code)(data.files, print);
            if (value !== undefined) print(value);
            for (const [path, text] of Object.entries(data.files)) data.files[path] = show(text);
          } catch (error) {
            print(String(error));
            answer.ok = false;
            answer.files = null;
          }
          answer.output = lines.join('\\n');
          postMessage(JSON.stringify(answer));
        };
        const run = (code, files, seconds) => new Promise(done => {
          const url = URL.createObjectURL(new Blob([`onmessage = ${work}`], { type: 'text/javascript' }));
          const worker = new Worker(url);
          const end = answer => {
            clearTimeout(clock);
            worker.terminate();
            URL.revokeObjectURL(url);
            done(answer);
          };
          const fail = output => end(JSON.stringify({ ok: false, output, files: null }));
          const clock = setTimeout(() => fail(`Fermato dopo ${seconds} secondi.`), seconds * 1000);
          worker.onmessage = ({ data }) => end(data);
          worker.onerror = event => fail(event.message || 'Il programma si è rotto.');
          worker.postMessage({ code, files });
        });
        </script>
        """
}
