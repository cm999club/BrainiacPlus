// NON VERIFICATO su un iPad vero: compila solo con l'SDK iOS.
#if canImport(UIKit)
import BrainiacLink
import Foundation
import WebKit

/// Esegue i programmini di [TabletScript] in una pagina di Safari che non si
/// vede e non ha rete.
@MainActor
final class TabletScriptRunner: NSObject, WKNavigationDelegate {
    private var page: WKWebView?
    private var opening: CheckedContinuation<Void, any Error>?

    func run(_ code: String, in space: TabletWorkspace) async -> TabletCommand.Outcome {
        do {
            let given = try space.texts(limit: TabletScript.biggestInput)
            let page = try await ready()
            // La pagina ferma da sé un programma troppo lungo; se non
            // risponde nemmeno lei, ricaricarla chiude l'attesa.
            let clock = Task {
                try await Task.sleep(for: .seconds(TabletScript.seconds + 5))
                self.page = nil
                // La fine di questa pagina non dice niente alla prossima.
                page.navigationDelegate = nil
                page.loadHTMLString("", baseURL: nil)
            }
            defer { clock.cancel() }
            let arguments: [String: Any] = ["code": code, "files": given, "seconds": TabletScript.seconds]
            let answer = try await page.callAsyncJavaScript(
                "return await run(code, files, seconds)", arguments: arguments, contentWorld: .page)
            // «Ferma» mentre girava: i file restano com'erano.
            try Task.checkCancellation()
            guard let text = answer as? String else { throw URLError(.cannotParseResponse) }
            let result = try JSONDecoder().decode(TabletScript.Result.self, from: Data(text.utf8))
            return TabletScript.apply(result, to: space, given: given)
        } catch {
            return TabletCommand.Outcome(text: "Il programma non è partito: \(error.localizedDescription)", ok: false)
        }
    }

    private func ready() async throws -> WKWebView {
        if let page { return page }
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        let fresh = WKWebView(frame: .zero, configuration: settings)
        fresh.navigationDelegate = self
        try await withCheckedThrowingContinuation { continuation in
            opening = continuation
            // Un indirizzo che non esiste: al lavoratore serve un'origine.
            fresh.loadHTMLString(TabletScript.page, baseURL: URL(string: "https://brainiacplus.invalid/"))
        }
        page = fresh
        return fresh
    }

    private func opened(_ error: (any Error)? = nil) {
        if let error { opening?.resume(throwing: error) } else { opening?.resume() }
        opening = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { opened() }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { opened(error) }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) { opened(error) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        page = nil
        opened(URLError(.cannotLoadFromNetwork))
    }
}
#endif
