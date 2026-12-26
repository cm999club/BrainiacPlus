// NON VERIFICATO su un iPad vero: compila solo con l'SDK iOS.
#if canImport(UIKit)
import BrainiacLink
import SwiftUI
import UIKit
import WebKit

/// «App creative»: quelle che girano dentro l'iPad.
struct CraftAppsView: View {
    let store: CraftStore

    @State private var opened: CraftWebApp?
    @State private var deleting: CraftWebApp?

    var body: some View {
        Page(title: CraftCopy.title, subtitle: CraftCopy.intro) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 16, alignment: .top)], spacing: 16) {
                ForEach(CraftWebApp.all) { app in
                    CraftCard(app: app, store: store, open: { opened = app }, delete: { deleting = app })
                }
            }
            Hint(text: CraftCopy.download)
        }
        .fullScreenCover(item: $opened) { CraftAppView(app: $0) }
        .alert(
            "Eliminare l'app dall'iPad?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting
        ) { app in
            Button("Elimina", role: .destructive) { store.delete(app) }
            Button("Annulla", role: .cancel) {}
        } message: { app in
            Text("Liberi \(ModelsCopy.size(app.bytes)). La potrai scaricare di nuovo quando vuoi.")
        }
        #if DEBUG
        // Per la foto della CI: scarica e apre da sola.
        .task {
            guard ProcessInfo.processInfo.environment["BRAINIAC_DEMO_CRAFT"] != nil, let app = CraftWebApp.all.first
            else { return }
            store.download(app)
            while store.phase(app) != .ready {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            }
            opened = app
        }
        #endif
    }
}

private struct CraftCard: View {
    let app: CraftWebApp
    let store: CraftStore
    let open: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                SymbolTile(symbol: "photo.on.rectangle.angled", tint: Neon.peach, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(app.title).font(.title3.bold())
                    Text(app.line).font(.subheadline).foregroundStyle(.secondary)
                    Text(CraftCopy.about(app)).font(.caption).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            switch store.phase(app) {
            case .ready:
                HStack(spacing: 10) {
                    Button(action: open) { Label("Apri", systemImage: "arrow.up.right.square") }
                        .buttonStyle(.neon(.warm))
                    Button("Elimina", role: .destructive, action: delete).buttonStyle(.neon(.danger))
                }
            case .downloading(let part):
                Bar(value: part)
                HStack {
                    Text("\(Int(part * 100)) %").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button("Ferma") { store.stop(app) }.buttonStyle(.neon(.quiet, .small))
                }
            case .checking:
                HStack(spacing: 10) {
                    ProgressView()
                    Text(CraftCopy.checking).font(.subheadline).foregroundStyle(.secondary)
                }
            case .failed(let reason):
                Warning(text: reason)
                download
            case .absent:
                download
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private var download: some View {
        Button { store.download(app) } label: { Label("Scarica sull'iPad", systemImage: "arrow.down.circle") }
            .buttonStyle(.neon(.violet))
    }
}

/// Un'app creativa a tutto schermo, con la barra di BrainiacPlus sopra.
struct CraftAppView: View {
    let app: CraftWebApp

    @Environment(\.dismiss) private var dismiss
    @State private var page = CraftPage()
    @State private var leaving = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Brand(nameShown: false)
                Text(app.title).font(.headline)
                Spacer()
                Button("Chiudi") { leaving = true }.buttonStyle(.neon(.quiet, .small))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            if let failure = page.failure {
                VStack(spacing: 16) {
                    Warning(text: failure)
                    Button("Riprova") { Task { await page.open(app) } }.buttonStyle(.neon(.warm))
                }
                .padding(24)
                .readableColumn()
                .frame(maxHeight: .infinity)
            } else {
                CraftWebView(page: page).ignoresSafeArea(edges: .bottom)
            }
        }
        .background { CosmicBackdrop() }
        .preferredColorScheme(.dark)
        .task { await page.open(app) }
        .onDisappear { page.close() }
        .confirmationDialog("Chiudere \(app.title)?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Chiudi", role: .destructive) { dismiss() }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text(CraftCopy.leaving)
        }
        // «Salva» nella pagina è uno scaricamento: si sceglie dove metterlo.
        .fileMover(isPresented: $page.saving, file: page.saved) { _ in page.forgetSaved() }
    }
}

private struct CraftWebView: UIViewRepresentable {
    let page: CraftPage

    func makeUIView(context: Context) -> WKWebView { page.view }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// La pagina web di un'app creativa: resta sul suo indirizzo di loopback, i
/// link fuori si aprono in Safari, i salvataggi passano dall'app File.
@MainActor
@Observable
final class CraftPage: NSObject {
    private(set) var failure: String?
    private(set) var saved: URL?
    var saving = false

    @ObservationIgnored private var site: CraftSite?
    @ObservationIgnored private var address: URL?
    @ObservationIgnored private var arriving: [ObjectIdentifier: URL] = [:]
    @ObservationIgnored private(set) lazy var view: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        #if DEBUG
        if CraftNotes.wanted != nil { CraftNotes.listen(configuration.userContentController) }
        #endif
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.isOpaque = false
        view.backgroundColor = .clear
        // La pagina è grande quanto lo spazio e usa i gesti per sé.
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.allowsLinkPreview = false
        #if DEBUG
        view.isInspectable = true
        #endif
        return view
    }()

    func open(_ app: CraftWebApp) async {
        failure = nil
        site?.close()
        let site = CraftSite(folder: CraftFiles.site(app), moved: app.moved)
        self.site = site
        do {
            let address = try await site.open()
            self.address = address
            view.load(URLRequest(url: address))
        } catch {
            failure = error.localizedDescription
        }
    }

    func close() {
        view.stopLoading()
        site?.close()
        site = nil
        forgetSaved()
    }

    func forgetSaved() {
        guard let saved else { return }
        try? FileManager.default.removeItem(at: saved.deletingLastPathComponent())
        self.saved = nil
    }

    private func isOurs(_ url: URL?) -> Bool {
        guard let url, let address else { return false }
        return url.scheme == "blob" || url.scheme == "about"
            || (url.scheme == address.scheme && url.host() == address.host() && url.port == address.port)
    }

    private func openOutside(_ url: URL?) {
        guard let url, url.scheme == "https" else { return }
        UIApplication.shared.open(url)
    }
}

extension CraftPage: WKNavigationDelegate, WKUIDelegate {
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        let url = navigationAction.request.url
        guard isOurs(url) else {
            openOutside(url)
            return .cancel
        }
        return navigationAction.shouldPerformDownload ? .download : .allow
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        openOutside(navigationAction.request.url)
        return nil
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) {
        failure = error.localizedDescription
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failure = "L'app si è fermata: forse le è mancata la memoria."
    }
}

extension CraftPage: WKDownloadDelegate {
    func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String
    ) async -> URL? {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        let name = suggestedFilename.replacingOccurrences(of: "/", with: "-")
        let target = folder.appending(path: name.isEmpty ? "senza-nome" : name)
        arriving[ObjectIdentifier(download)] = target
        return target
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = arriving.removeValue(forKey: ObjectIdentifier(download)) else { return }
        forgetSaved()
        saved = file
        saving = true
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        guard let file = arriving.removeValue(forKey: ObjectIdentifier(download)) else { return }
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }
}

#if DEBUG
/// Per la foto della CI: scrive in un file quello che la pagina dice, perché
/// da uno schermo vuoto non si capisce cosa è andato storto.
@MainActor
private final class CraftNotes: NSObject, WKScriptMessageHandler {
    static let wanted = ProcessInfo.processInfo.environment["BRAINIAC_DEMO_CRAFT"]
    private let file = URL.documentsDirectory.appending(path: "app-creativa.txt")

    static func listen(_ controller: WKUserContentController) {
        controller.add(CraftNotes(), name: "notes")
        controller.addUserScript(
            WKUserScript(
                source: script.replacing("QUIET", with: wanted == "quiet" ? "true" : "false"),
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let line = Data("\(Date.now.ISO8601Format()) \(message.body)\n".utf8)
        guard let handle = try? FileHandle(forWritingTo: file) else {
            try? line.write(to: file)
            return
        }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    }

    private static let script = """
        (() => {
          const say = (kind, ...words) =>
            webkit.messageHandlers.notes.postMessage(kind + ': ' + words.map(String).join(' '));
          for (const kind of ['log', 'info', 'warn', 'error']) {
            const usual = console[kind];
            console[kind] = (...words) => { say(kind, ...words); usual.apply(console, words); };
          }
          addEventListener('error', (e) => say('broken', e.message ?? e.target?.src ?? e.target?.href), true);
          addEventListener('unhandledrejection', (e) => say('rejected', e.reason));
          const adapter = navigator.gpu?.requestAdapter;
          if (adapter) {
            GPU.prototype.requestAdapter = async function (...rest) {
              const found = await adapter.apply(this, rest);
              say('adapter', found, found?.info?.vendor, found?.info?.architecture);
              return found;
            };
          }
          const open = HTMLCanvasElement.prototype.getContext;
          HTMLCanvasElement.prototype.getContext = function (kind, ...rest) {
            const context = open.call(this, kind, ...rest);
            say('context', kind, context);
            if (context?.getParameter) {
              for (const name of ['RENDERER', 'VERSION', 'MAX_TEXTURE_SIZE', 'MAX_SAMPLES', 'MAX_ARRAY_TEXTURE_LAYERS']) {
                say('graphics', name, context.getParameter(context[name]));
              }
              say('graphics', context.getSupportedExtensions());
            }
            return context;
          };
          // Quale comando della grafica fallisce: dopo ognuno si chiede
          // l'errore, che poi la pagina ritrova quando lo chiede lei.
          const quiet = QUIET;
          const graphics = WebGL2RenderingContext.prototype;
          const error = graphics.getError;
          let kept = 0;
          let told = 0;
          const brief = (value) => ArrayBuffer.isView(value) ? value.constructor.name + value.length : String(value);
          for (const name of Object.getOwnPropertyNames(graphics)) {
            const usual = Object.getOwnPropertyDescriptor(graphics, name).value;
            if (typeof usual !== 'function' || name === 'getError' || name === 'constructor') { continue; }
            graphics[name] = function (...rest) {
              const answer = usual.apply(this, rest);
              const wrong = error.call(this);
              if (wrong) {
                kept ||= wrong;
                told += 1;
                if (told <= 40) { say('gl', '0x' + wrong.toString(16), name, rest.map(brief).join(',')); }
              }
              return answer;
            };
          }
          graphics.getError = function () {
            const wrong = kept;
            kept = 0;
            return quiet ? 0 : wrong;
          };
          let frames = 0;
          const count = () => { frames += 1; requestAnimationFrame(count); };
          count();
          setInterval(() => {
            const canvas = document.querySelector('canvas');
            say('state', navigator.gpu ? 'webgpu' : 'no webgpu', 'frames', frames, 'canvas',
              canvas?.width, canvas?.height, canvas?.clientWidth, canvas?.clientHeight,
              document.querySelector('[id$=_loading]') ? 'loading' : 'started');
          }, 5000);
        })();
        """
}
#endif
#endif
