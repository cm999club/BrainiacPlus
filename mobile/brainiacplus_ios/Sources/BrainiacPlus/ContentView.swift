// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// Tre stati: non collegato, collegato e fermo, in trasmissione. In mezzo,
/// «mi collego…» con «Annulla» sempre a portata.
struct ContentView: View {
    @Bindable var client: LinkClient

    @State private var showingScanner = false
    @State private var scannerHint: String?
    @State private var manualOpen = false
    @State private var manualAddress = ""
    @State private var manualInvite = ""
    @State private var confirmingForget = false

    private var store: LinkStore { client.store }

    private enum Screen {
        case notLinked, linkedIdle, busy, streaming
    }

    private var screen: Screen {
        switch client.phase {
        case .streaming: return .streaming
        case .pairing, .connecting, .waitingToRetry: return .busy
        case .idle: return store.saved?.canStream == true ? .linkedIdle : .notLinked
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch screen {
                case .notLinked: notLinkedView
                case .linkedIdle: linkedIdleView
                case .busy: busyView
                case .streaming: streamingView
                }
            }
            .padding()
            .readableColumn()
            .navigationTitle("BrainiacPlus")
            .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: $showingScanner) { scannerSheet }
        .alert(
            "Collegare questo \(ThisDevice.name)?",
            isPresented: Binding(
                get: { client.pendingLink != nil },
                set: { if !$0 { client.dismissPending() } }
            )
        ) {
            Button("Collega") { client.acceptPending() }
            Button("Ignora", role: .cancel) { client.dismissPending() }
        } message: {
            Text(LinkCopy.confirmLink(client.pendingLink?.host ?? ""))
        }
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

    // MARK: - Non collegato

    private var notLinkedView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Parla al computer da un'altra stanza")
                    .font(.title2.bold())
                Text("Sul computer apri Impostazioni → Telefoni → Collega un telefono → iPhone: compare un QR\(ThisDevice.name == "iPad" ? " che va bene anche per l'iPad" : ""). Inquadralo da qui.")
                    .foregroundStyle(.secondary)

                Button {
                    scannerHint = nil
                    showingScanner = true
                } label: {
                    Label("Inquadra il QR del computer", systemImage: "qrcode.viewfinder")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                reasonView

                DisclosureGroup("Non riesci a inquadrarlo? Scrivilo a mano", isExpanded: $manualOpen) {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Indirizzo del computer, es. 192.168.1.20:9465", text: $manualAddress)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                        TextField("Invito (8 caratteri, sotto il QR)", text: $manualInvite)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                        Button("Collega") { connectManually() }
                            .buttonStyle(.bordered)
                            .disabled(manualAddress.trimmingCharacters(in: .whitespaces).isEmpty
                                || normalizePairingCode(manualInvite).isEmpty)
                    }
                    .padding(.top, 8)
                }

                nameField
            }
        }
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

    // MARK: - Collegato, fermo

    private var linkedIdleView: some View {
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                Text("Collegato a \(store.saved?.desktopName ?? "il computer")")
                    .font(.title3.bold())
                Text("Questo \(ThisDevice.name) si presenta come «\(store.deviceName)»")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)

            Button {
                client.talk()
            } label: {
                Label("Parla", systemImage: "mic.fill")
                    .font(.title2.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Text("Il computer ti ascolta finché non premi «Ferma»; intanto lo schermo resta acceso.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            reasonView

            if !client.conversation.isEmpty {
                conversationList
            } else {
                Spacer()
            }

            HStack {
                Button("Nuovo QR") {
                    scannerHint = nil
                    showingScanner = true
                }
                Spacer()
                Button("Scollega questo \(ThisDevice.name)", role: .destructive) {
                    confirmingForget = true
                }
            }
            .font(.footnote)

            nameField
        }
    }

    // MARK: - Mi collego / riprovo

    private var busyView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)
            Text(busyLine)
                .font(.headline)
                .multilineTextAlignment(.center)
            reasonView
            if !client.conversation.isEmpty {
                conversationList
            } else {
                Spacer()
            }
            Button(role: .cancel) {
                client.stop()
            } label: {
                Label("Annulla", systemImage: "xmark")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.bordered)
        }
    }

    private var busyLine: String {
        switch client.phase {
        case .pairing(let toward): return "Collego l'\(ThisDevice.name) \(toward)…"
        case .connecting(let toward): return "Mi collego \(toward)…"
        case .waitingToRetry(let seconds): return "Riprovo fra \(seconds) s…"
        case .idle, .streaming: return ""
        }
    }

    // MARK: - In trasmissione

    private var streamingView: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Circle()
                    .fill(liveColor)
                    .frame(width: 12, height: 12)
                VStack(alignment: .leading, spacing: 2) {
                    Text(describeCoreState(client.coreState))
                        .font(.headline)
                    Text("Trasmetto a \(store.saved?.desktopName ?? "il computer")")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(12)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))

            conversationList

            Toggle("Leggi le risposte ad alta voce", isOn: $client.speakReplies)
                .font(.subheadline)

            Button(role: .destructive) {
                client.stop()
            } label: {
                Label("Ferma", systemImage: "stop.fill")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        }
    }

    private var liveColor: Color {
        switch client.coreState {
        case "unavailable", "off": return .orange
        case "answering": return .purple
        default: return .green
        }
    }

    // MARK: - Pezzi comuni

    @ViewBuilder
    private var reasonView: some View {
        if let message = client.message {
            Label {
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .font(.callout)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var conversationList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if client.conversation.isEmpty {
                        Text("Di' «Brainiac, che ore sono?»: qui vedi cosa ha capito il computer e cosa risponde.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 24)
                    }
                    ForEach(client.conversation.entries) { entry in
                        ConversationBubble(entry: entry)
                            .id(entry.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // La più recente in fondo, e la vista la segue.
            .onChange(of: client.conversation.entries.last?.id) { _, last in
                guard let last else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(last, anchor: .bottom)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Nome di questo \(ThisDevice.name)")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(ThisDevice.name, text: Binding(
                get: { store.deviceName },
                set: { store.setDeviceName($0) }
            ))
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
        }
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
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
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

private struct ConversationBubble: View {
    let entry: ConversationLog.Entry

    var body: some View {
        let fromComputer = entry.speaker == .reply
        HStack {
            if !fromComputer { Spacer(minLength: 40) }
            Text(entry.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    fromComputer ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.15),
                    in: RoundedRectangle(cornerRadius: 14)
                )
                .accessibilityLabel(fromComputer ? "Il computer: \(entry.text)" : "Ha capito: \(entry.text)")
            if fromComputer { Spacer(minLength: 40) }
        }
    }
}
#endif
