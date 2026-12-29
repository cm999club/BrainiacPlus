// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// Le attività che il computer fa da solo. Da qui si guardano, si mettono in
/// pausa e si fanno partire; accenderle resta al computer.
struct AutomationsView: View {
    let session: SessionClient

    @Environment(Router.self) private var router
    @State private var live: Live<PhoneAutomationList>
    /// Quella su cui il computer sta rispondendo.
    @State private var acting: String?

    init(session: SessionClient) {
        self.session = session
        _live = State(initialValue: Live {
            try await session.read("automations.list", as: PhoneAutomationList.parse)
        })
    }

    var body: some View {
        Page(
            title: AutomationCopy.title,
            subtitle: "Quello che il computer fa da solo, anche quando non ci sei",
            actions: live.value?.canCreate == true
                ? [PageAction(title: AutomationCopy.new, symbol: "plus", kind: .warm, disabled: !session.isOpen) {
                    router.open(.newAutomation)
                }] : [],
            refresh: { await live.refresh() }
        ) {
            LinkCard(session: session)
            if session.isOpen || live.value != nil {
                LiveContent(live: live) { list in
                    if !list.canRun { Hint(text: AutomationCopy.cannotCreate) }
                    if list.automations.isEmpty { empty }
                    FullGrid(count: list.automations.count, minimum: 380) {
                        ForEach(list.automations) { item in
                            AutomationCard(
                                item: item, acting: acting == item.id,
                                pause: list.canPause && item.active ? { act("automations.pause", item) } : nil,
                                run: list.canRun && item.standing != .toFix
                                    ? { act("automations.run", item) } : nil)
                        }
                    }
                }
            }
        }
        .task(id: session.isOpen) { if session.isOpen { await live.follow() } }
    }

    private var empty: some View {
        HStack(spacing: 16) {
            Lei(pose: .idle, height: 200)
            Hint(text: AutomationCopy.empty)
        }
        .padding(18)
        .glass()
    }

    private func act(_ method: String, _ item: PhoneAutomationItem) {
        guard acting == nil else { return }
        acting = item.id
        Task {
            _ = await session.automation(method, ["id": .string(item.id)])
            await live.refresh()
            acting = nil
        }
    }
}

private struct AutomationCard: View {
    let item: PhoneAutomationItem
    let acting: Bool
    /// Nil dove da questo dispositivo non si può.
    let pause: (() -> Void)?
    let run: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                SymbolTile(symbol: "calendar.badge.clock", tint: tint, size: 46)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name).font(.headline).fixedSize(horizontal: false, vertical: true)
                    let line = AutomationCopy.line(item)
                    if !line.isEmpty {
                        Text(line)
                            .font(.subheadline)
                            .foregroundStyle(Neon.peach)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Tag(text: item.standing.word, tint: tint)
            }
            if !item.description.isEmpty {
                Text(item.description).font(.subheadline).foregroundStyle(.secondary).lineLimit(4)
            }
            if let history = AutomationCopy.history(item) {
                Text(history).font(.caption).foregroundStyle(.secondary)
            }
            if item.lastFailed { Warning(text: "L'ultima volta non è riuscita: il perché è nello storico, sul computer.") }
            if pause != nil || run != nil {
                Spacer(minLength: 0)
                Flow(spacing: 10) {
                    if let run {
                        Button(action: run) { Label("Fallo adesso", systemImage: "play.fill") }
                            .buttonStyle(.neon(.violet, .small))
                            .disabled(item.isRunning)
                    }
                    if let pause {
                        Button(action: pause) { Label("Metti in pausa", systemImage: "pause.fill") }
                            .buttonStyle(.neon(.quiet, .small))
                    }
                    if acting || item.isRunning { ProgressView().frame(height: 38) }
                }
                .disabled(acting)
            }
        }
        .padding(18)
        // Le schede di una riga sono alte uguali, coi pulsanti in fondo.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glass()
    }

    private var tint: Color {
        switch item.standing {
        case .active: return Neon.green
        case .toFix, .stopped: return Neon.amber
        case .paused, .unconfirmed, .byHand: return Neon.lilac
        }
    }
}

/// Un'attività nuova: cosa fare e quando. Nasce in pausa.
struct NewAutomationView: View {
    let session: SessionClient

    @Environment(Router.self) private var router
    @State private var name = ""
    @State private var instruction = ""
    @State private var schedule = AutomationCopy.quick[0].cron
    @State private var ownSchedule = ""
    @State private var writesSchedule = false
    @State private var sending = false

    private var params: [String: LinkJSON]? {
        AutomationCopy.params(name: name, instruction: instruction, schedule: writesSchedule ? ownSchedule : schedule)
    }

    var body: some View {
        Page(title: AutomationCopy.new, column: 720) {
            GlassSection(title: "Cosa deve fare", symbol: "sparkles") {
                TextField(
                    "Per esempio: cerca tre notizie sul pane e scrivimi un riassunto", text: $instruction,
                    axis: .vertical
                )
                .lineLimit(3...8)
                .fieldGlass()
            }
            GlassSection(title: "Quando", symbol: "clock") {
                Flow(spacing: 10) {
                    ForEach(AutomationCopy.quick, id: \.cron) { option in
                        ChoiceChip(title: option.label, selected: !writesSchedule && schedule == option.cron) {
                            writesSchedule = false
                            schedule = option.cron
                        }
                    }
                    ChoiceChip(title: "Altro…", selected: writesSchedule) { writesSchedule = true }
                }
                if writesSchedule {
                    TextField("Per esempio: ogni venerdì alle 18", text: $ownSchedule)
                        .fieldGlass()
                }
            }
            GlassSection(title: "Come si chiama", symbol: "textformat") {
                TextField("Rassegna del mattino", text: $name)
                    .submitLabel(.done)
                    .fieldGlass()
            }
            Hint(text: AutomationCopy.born)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: create) {
                Label(sending ? "Creo…" : "Crea", systemImage: "checkmark")
            }
            .buttonStyle(.neon(.warm, .large, wide: true))
            .disabled(params == nil || sending || !session.isOpen)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .readableColumn(520)
            .overNight()
        }
    }

    private func create() {
        guard let params, !sending else { return }
        sending = true
        Task {
            if await session.automation("automations.create", params) { router.back() }
            sending = false
        }
    }
}
#endif
