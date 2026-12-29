// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// Perché da qui il Core parla soltanto, e il modo di cambiarlo: chiedere il
/// permesso al computer (il sì si dà là) o passare ad Agente. Non si vede
/// quando l'agente può già lavorare, né con un computer di prima.
struct AgentAccessCard: View {
    let session: SessionClient
    /// Rimanda l'ultima richiesta; nil: non c'è niente da rimandare.
    let resend: (@MainActor () -> Void)?

    @State private var calling = false
    /// È diventato possibile mentre si guardava: si propone di rimandare.
    @State private var justOpened = false

    var body: some View {
        Group {
            if let access = session.access {
                card(for: access)
            }
        }
        .onChange(of: session.access) { old, new in
            guard let new else { return }
            if !new.works {
                justOpened = false
            } else if let old, !old.works {
                justOpened = true
            }
        }
    }

    @ViewBuilder private func card(for access: PhoneAgentAccess) -> some View {
        if access.works {
            if justOpened, let resend {
                pane(
                    symbol: "checkmark", tint: Neon.lilac,
                    title: AccessCopy.readyTitle, text: AccessCopy.readyBody,
                    close: { justOpened = false }
                ) {
                    button(AccessCopy.resend) {
                        justOpened = false
                        resend()
                    }
                }
            }
        } else if access.allowed {
            pane(
                symbol: "sparkles", title: access.mode == "plan" ? AccessCopy.planTitle : AccessCopy.chatTitle,
                text: AccessCopy.modeBody
            ) {
                button(AccessCopy.useAgent) { call { await session.useAgent() } }
            }
        } else if access.asking {
            pane(symbol: nil, title: AccessCopy.waitTitle, text: AccessCopy.waitBody) { EmptyView() }
        } else if !session.accessInviteClosed {
            pane(
                symbol: "lock", title: access.refused ? AccessCopy.noTitle : AccessCopy.title,
                text: AccessCopy.body, close: { session.accessInviteClosed = true }
            ) {
                button(access.refused ? AccessCopy.askAgain : AccessCopy.ask) { call { await session.askAccess() } }
            }
        }
    }

    /// [symbol] nil: si aspetta il computer.
    private func pane<Action: View>(
        symbol: String?, tint: Color = Neon.peach, title: String, text: String,
        close: (() -> Void)? = nil, @ViewBuilder action: () -> Action
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Group {
                    if let symbol {
                        Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(tint)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text(text).font(.footnote).foregroundStyle(.white.opacity(0.8))
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let close {
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Chiudi")
                    .padding(.top, -10)
                    .padding(.trailing, -8)
                }
            }
            action()
        }
        .padding(14)
        .background(Neon.deep.opacity(0.94), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(tint.opacity(0.45), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .padding(.bottom, 4)
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.neon(.violet, wide: true))
            .disabled(calling)
    }

    private func call(_ action: @escaping @MainActor () async -> Void) {
        guard !calling else { return }
        calling = true
        Task {
            await action()
            calling = false
        }
    }
}
#endif
