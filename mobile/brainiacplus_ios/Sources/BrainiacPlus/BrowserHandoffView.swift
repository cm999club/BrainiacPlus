// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI
import UIKit

/// Cosa torna da una richiesta alla pagina del computer.
enum BrowserAnswer {
    case page(PhoneBrowserPage)
    /// Il controllo è già tornato all'agente.
    case over
    case failed(String)
}

/// L'agente passa il browser alla persona: si prende da qui, si restituisce,
/// o si dice «Non adesso».
struct HandoffCard: View {
    let item: PhoneInteractionItem
    let handoff: PhoneHandoffItem
    let session: SessionClient

    @State private var open = false
    @State private var sending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(item.title).font(.headline)
            Hint(text: handoff.remote ? HandoffCopy.privateText : HandoffCopy.onComputerOnly)
            if session.canAnswer {
                VStack(alignment: .leading, spacing: 10) {
                    if handoff.remote {
                        Button(HandoffCopy.take) { open = true }.buttonStyle(.neon(.warm))
                    }
                    Button(HandoffCopy.giveBack) { answer(HandoffCopy.giveBack) }.buttonStyle(.neon(.quiet))
                    Button(HandoffCopy.notNow) { answer(HandoffCopy.notNow) }.buttonStyle(.neon(.quiet))
                }
                .disabled(sending)
            }
        }
        .fullScreenCover(isPresented: $open) {
            BrowserHandoffView(id: item.id, session: session) { answer(HandoffCopy.giveBack) }
        }
    }

    private func answer(_ label: String) {
        sending = true
        Task {
            _ = await session.handBack(item, label)
            sending = false
        }
    }
}

/// La pagina del computer: una foto che si aggiorna, i tocchi e il testo che
/// tornano al computer. Chiudere non risponde: la card resta dov'era.
private struct BrowserHandoffView: View {
    let id: String
    let session: SessionClient
    let giveBack: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var page: PhoneBrowserPage?
    @State private var problem: String?
    @State private var text = ""
    @State private var busy = false
    /// Quanto è ingrandita la pagina, e quanto lo era prima delle due dita.
    @State private var zoom = 1.0
    @State private var settledZoom = 1.0

    /// Ogni quanto si rifà la foto a pagina ferma.
    private static let every = Duration.seconds(2)

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                if let page, !page.secure { note(HandoffCopy.notSecure) }
                if let problem { note(problem) }
                picture.frame(maxWidth: .infinity, maxHeight: .infinity)
                keys
                field
                Text(HandoffCopy.privateText).font(.caption).foregroundStyle(.secondary)
                Button(HandoffCopy.giveBack) {
                    dismiss()
                    giveBack()
                }
                .buttonStyle(.neon(.warm))
            }
            .padding(12)
            .background { CosmicBackdrop() }
            .navigationTitle(page?.site ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Chiudi") { dismiss() }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                if !busy { await ask(nil) }
                do { try await Task.sleep(for: Self.every) } catch { break }
            }
        }
    }

    @ViewBuilder private var picture: some View {
        if let page, let image = UIImage(data: page.jpeg) {
            GeometryReader { space in
                let scale = min(space.size.width / page.width, space.size.height / page.height) * zoom
                ScrollView([.horizontal, .vertical]) {
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: page.width * scale, height: page.height * scale)
                        .contentShape(Rectangle())
                        .onTapGesture { point in
                            send(.tap(x: point.x / scale, y: point.y / scale))
                        }
                        .accessibilityLabel(HandoffCopy.page)
                        .frame(minWidth: space.size.width, minHeight: space.size.height)
                }
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { zoom = min(max(settledZoom * $0.magnification, 1), 4) }
                        .onEnded { _ in settledZoom = zoom }
                )
            }
        } else {
            ProgressView()
        }
    }

    private var keys: some View {
        HStack {
            key("Pagina precedente", "arrow.left", .back)
            key("Scorri su", "chevron.up", .scroll(-(page?.height ?? 600) * 0.7))
            key("Scorri giù", "chevron.down", .scroll((page?.height ?? 600) * 0.7))
            key("Cancella", "delete.left", .key("Backspace"))
            key("Campo dopo", "arrow.right.to.line", .key("Tab"))
            key("Invio", "return", .key("Enter"))
        }
        .disabled(busy)
    }

    private func key(_ title: String, _ symbol: String, _ touch: BrowserTouch) -> some View {
        Button { send(touch) } label: {
            Image(systemName: symbol).frame(maxWidth: .infinity, minHeight: 44)
        }
        .accessibilityLabel(title)
    }

    private var field: some View {
        HStack(spacing: 10) {
            Group {
                if page?.field == "password" {
                    SecureField(HandoffCopy.secretHint, text: $text)
                } else {
                    TextField(HandoffCopy.typeHint, text: $text)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .fieldGlass()
            Button { type() } label: {
                Image(systemName: "arrow.up.circle.fill").font(.title)
            }
            .accessibilityLabel("Scrivi nella pagina")
            .disabled(busy || text.isEmpty)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(Neon.amber)
    }

    private func type() {
        let typed = text
        Task {
            // Resta nel campo solo se non è partito.
            if await ask(.text(typed)) { text = "" }
        }
    }

    private func send(_ touch: BrowserTouch) {
        guard !busy else { return }
        Task { await ask(touch) }
    }

    @discardableResult
    private func ask(_ touch: BrowserTouch?) async -> Bool {
        busy = true
        defer { busy = false }
        switch await session.browserPage(id, touch) {
        case .page(let next):
            page = next
            problem = nil
            return true
        case .over:
            dismiss()
            return false
        case .failed(let reason):
            problem = reason
            return false
        }
    }
}
#endif
