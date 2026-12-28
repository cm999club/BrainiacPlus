// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI

/// Il globo nella testata della chat: internet **del computer**, dove lavora
/// l'agente, col pallino verde o rosso come sul computer. La rete
/// dell'iPhone la dice già il collegamento, quando cade. Un tocco dice in
/// parole quello che il pallino dice col colore.
struct ComputerInternetGlobe: View {
    let internet: PhoneInternet

    /// La scritta che si apre quando la rete del computer cade.
    @State private var isDropped = false
    @State private var isExplained = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let shownFor: Duration = .milliseconds(2500)

    var body: some View {
        Button { isExplained = true } label: {
            HStack(spacing: 6) {
                if isDropped {
                    Text(ComputerCopy.internetDropped)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }
                Image(systemName: "globe")
                    .overlay(alignment: .bottomTrailing) {
                        Circle()
                            .fill(internet.works ? Color.green : Color.red)
                            .frame(width: 8, height: 8)
                            .background { Circle().fill(Neon.night).padding(-1.5) }
                            .offset(x: 3, y: 3)
                    }
            }
        }
        .accessibilityLabel(ComputerCopy.internet(internet))
        .popover(isPresented: $isExplained) {
            Text(ComputerCopy.internet(internet))
                .font(.subheadline)
                .padding()
                .presentationCompactAdaptation(.popover)
        }
        .onChange(of: internet) { before, now in
            guard before.works != now.works else { return }
            AccessibilityNotification.Announcement(ComputerCopy.internet(now)).post()
            withAnimation(reduceMotion ? nil : .easeOut) { isDropped = !now.works }
        }
        .task(id: isDropped) {
            guard isDropped else { return }
            do { try await Task.sleep(for: Self.shownFor) } catch { return }
            withAnimation(reduceMotion ? nil : .easeOut) { isDropped = false }
        }
    }
}
#endif
