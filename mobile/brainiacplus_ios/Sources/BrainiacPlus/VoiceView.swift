// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// «Voce»: parli da un'altra stanza e il computer ti risponde. Non
/// collegato, collegato e fermo, in trasmissione; in mezzo, «mi collego…»
/// con «Annulla» sempre a portata.
struct VoiceView: View {
    @Bindable var client: LinkClient

    @Environment(Router.self) private var router

    private var store: LinkStore { client.store }

    private enum Screen {
        case notLinked, idle, busy, streaming
    }

    private var screen: Screen {
        switch client.phase {
        case .streaming: return .streaming
        case .pairing, .connecting, .waitingToRetry: return .busy
        case .idle: return store.saved?.canStream == true ? .idle : .notLinked
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            Page(title: AppSection.voice.title, subtitle: "Parla al computer da un'altra stanza", column: 900) {
                if screen == .notLinked {
                    invite
                } else {
                    stage
                    ReasonNote(client: client)
                    if !client.conversation.isEmpty || screen == .streaming { conversation }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if screen != .notLinked { controls.overNight() }
            }
            // La più recente in fondo, e la vista la segue.
            .onChange(of: client.conversation.entries.last?.id) { _, last in
                guard let last else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
    }

    // MARK: - Non collegato

    private var invite: some View {
        VStack(spacing: 18) {
            Lei(pose: .talking, height: 320)
            Text("Prima collega il computer").font(.title2.weight(.heavy))
            Text("Poi dici «Brainiac, che ore sono?» da qualunque stanza: il computer ti ascolta e ti risponde qui.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            Button { router.open(.link) } label: {
                Label("Inquadra il QR del computer", systemImage: "qrcode.viewfinder")
            }
            .buttonStyle(.neon(.warm, .large))
            ReasonNote(client: client)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    // MARK: - «Lei» e cosa succede

    private var stage: some View {
        VStack(spacing: 14) {
            Bubble(text: line)
            Lei(pose: pose, height: client.conversation.isEmpty ? 340 : 220)
            if screen == .busy { ProgressView() }
            if let name = store.saved?.desktopName {
                HStack(spacing: 8) {
                    Circle().fill(light).frame(width: 9, height: 9).accessibilityHidden(true)
                    Text(screen == .streaming ? "Trasmetto a \(name)" : "Collegato a \(name)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Capelli lunghi mentre parla e lavora, corti quando ti accoglie.
    private var pose: Lei.Pose {
        switch screen {
        case .streaming: return client.coreState == "answering" ? .thinking : .talking
        case .busy: return .idle
        case .idle, .notLinked: return .hello
        }
    }

    private var line: String {
        switch client.phase {
        case .pairing(let toward): return "Collego l'\(ThisDevice.name) \(toward)…"
        case .connecting(let toward): return "Mi collego \(toward)…"
        case .waitingToRetry(let seconds): return "Riprovo fra \(seconds) s…"
        case .streaming: return describeCoreState(client.coreState)
        case .idle: return "Quando vuoi, ti ascolto"
        }
    }

    private var light: Color {
        guard screen == .streaming else { return screen == .busy ? Neon.amber : Neon.green }
        switch client.coreState {
        case "unavailable", "off": return Neon.amber
        case "answering": return Neon.magenta
        default: return Neon.green
        }
    }

    // MARK: - Pulsanti

    private var controls: some View {
        VStack(spacing: 12) {
            switch screen {
            case .streaming:
                Toggle("Leggi le risposte ad alta voce", isOn: $client.speakReplies)
                    .font(.subheadline)
                    .tint(Neon.coral)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Neon.night.opacity(0.85), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                Button(role: .destructive) { client.stop() } label: { Label("Ferma", systemImage: "stop.fill") }
                    .buttonStyle(.neon(.violet, .large, wide: true))
            case .busy:
                Button(role: .cancel) { client.stop() } label: { Label("Annulla", systemImage: "xmark") }
                    .buttonStyle(.neon(.quiet, .large, wide: true))
            case .idle, .notLinked:
                Button { client.talk() } label: { Label("Parla", systemImage: "mic.fill") }
                    .buttonStyle(.neon(.warm, .large, wide: true))
                Text("Il computer ti ascolta finché non premi «Ferma»; intanto lo schermo resta acceso.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .readableColumn(520)
    }

    // MARK: - Cosa vi siete detti

    private var conversation: some View {
        VStack(alignment: .leading, spacing: 10) {
            if client.conversation.isEmpty {
                Hint(text: "Di' «Brainiac, che ore sono?»: qui vedi cosa ha capito il computer e cosa risponde.")
            }
            ForEach(client.conversation.entries) { entry in
                let fromComputer = entry.speaker == .reply
                MessageBubble(
                    message: PhoneChatMessage(
                        id: "\(entry.id)", role: fromComputer ? "assistant" : "user", content: entry.text),
                    speaker: "Il computer"
                )
                .id(entry.id)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Perché il collegamento non va, con le parole del computer o le nostre.
private struct ReasonNote: View {
    let client: LinkClient

    var body: some View {
        if let message = client.message { Warning(text: message) }
    }
}

/// Il collegamento al computer: il QR, l'indirizzo a mano, il nome di questo
/// dispositivo, scollegarsi.
struct LinkView: View {
    @Bindable var client: LinkClient

    @State private var showingScanner = false
    @State private var scannerHint: String?
    @State private var manualOpen = false
    @State private var manualAddress = ""
    @State private var manualInvite = ""
    @State private var confirmingForget = false

    private var store: LinkStore { client.store }

    var body: some View {
        Page(title: "Il tuo computer", column: 760) {
            if let saved = store.saved {
                linked(saved)
            } else {
                notLinked
            }
            if case .pairing(let toward) = client.phase {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Collego l'\(ThisDevice.name) \(toward)…")
                    Spacer(minLength: 8)
                    Button("Annulla") { client.stop() }.buttonStyle(.neon(.quiet, .small))
                }
            }
            ReasonNote(client: client)
            GlassSection(title: "Nome di questo \(ThisDevice.name)", symbol: ThisDevice.name == "iPad" ? "ipad" : "iphone") {
                TextField(ThisDevice.name, text: Binding(
                    get: { store.deviceName },
                    set: { store.setDeviceName($0) }
                ))
                .autocorrectionDisabled()
                .fieldGlass()
                Hint(text: "Il computer lo mostra nell'elenco dei telefoni collegati.")
            }
            if store.saved == nil { byHand }
        }
        .sheet(isPresented: $showingScanner) { scannerSheet }
        .confirmationDialog(
            "Scollegare questo \(ThisDevice.name)?",
            isPresented: $confirmingForget,
            titleVisibility: .visible
        ) {
            Button("Scollega", role: .destructive) { client.forget() }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("L'\(ThisDevice.name) dimentica il computer. Sul computer resta nell'elenco finché non lo scolleghi anche da lì (Impostazioni → Telefoni).")
        }
    }

    private func linked(_ saved: SavedLink) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                SymbolTile(symbol: "desktopcomputer", tint: Neon.peach, size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Collegato a \(saved.desktopName ?? "il computer")").font(.title3.bold())
                    Text("Questo \(ThisDevice.name) si presenta come «\(store.deviceName)»")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 10) {
                Button(action: scan) { Label("Nuovo QR", systemImage: "qrcode.viewfinder") }
                    .buttonStyle(.neon(.quiet))
                Button("Scollega", role: .destructive) { confirmingForget = true }
                    .buttonStyle(.neon(.danger))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }

    private var notLinked: some View {
        HStack(alignment: .center, spacing: 18) {
            Lei(pose: .hello, height: 240)
            VStack(alignment: .leading, spacing: 14) {
                Text(BoardCopy.linkTitle).font(.title2.weight(.heavy))
                Text("Sul computer apri Impostazioni → Telefoni → Collega un telefono → iPhone: compare un QR\(ThisDevice.name == "iPad" ? " che va bene anche per l'iPad" : ""). Inquadralo da qui.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: scan) { Label("Inquadra il QR", systemImage: "qrcode.viewfinder") }
                    .buttonStyle(.neon(.warm))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(stroke: Neon.orange.opacity(0.5))
    }

    private var byHand: some View {
        DisclosureGroup("Non riesci a inquadrarlo? Scrivilo a mano", isExpanded: $manualOpen) {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Indirizzo del computer, es. 192.168.1.20:9465", text: $manualAddress)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .fieldGlass()
                TextField("Invito (8 caratteri, sotto il QR)", text: $manualInvite)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .fieldGlass()
                Button("Collega") { connectManually() }
                    .buttonStyle(.neon(.violet))
                    .disabled(manualAddress.trimmingCharacters(in: .whitespaces).isEmpty
                        || normalizePairingCode(manualInvite).isEmpty)
            }
            .padding(.top, 12)
        }
        .padding(18)
        .glass()
    }

    private func scan() {
        scannerHint = nil
        showingScanner = true
    }

    private func connectManually() {
        guard let address = HostPort.parse(manualAddress, defaultPort: defaultLinkPort) else {
            // Riusa la riga del motivo: niente alert per un refuso.
            client.explain(LinkCopy.badAddress)
            return
        }
        let invite = normalizePairingCode(manualInvite)
        // Niente impronta a mano: il computer che risponde la prima volta
        // viene ricordato (vedi `LinkClient.pairByHand`).
        client.pairByHand(address, invite: invite)
    }

    private var scannerSheet: some View {
        NavigationStack {
            QRScannerView(
                onLink: { raw in
                    showingScanner = false
                    client.handle(rawLink: raw)
                },
                onProblem: { hint in
                    scannerHint = hint
                }
            )
            .ignoresSafeArea(edges: .bottom)
            .overlay(alignment: .bottom) {
                Text(scannerHint ?? "Inquadra il QR che il computer mostra in Impostazioni → Telefoni → Collega un telefono.")
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .padding()
            }
            .navigationTitle("Inquadra il QR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Chiudi") { showingScanner = false }
                }
            }
        }
    }
}
#endif
