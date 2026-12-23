import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Come si chiama il dispositivo in mano alla persona: la stessa app gira su
/// iPhone e su iPad, e le frasi devono dire quello giusto.
public enum ThisDevice {
    /// «iPhone» o «iPad». L'articolo è lo stesso («l'», «questo»), quindi
    /// nelle frasi cambia solo il nome.
    public static let name = name(machine: machine)

    /// `iPad16,3` → «iPad»; tutto il resto è un iPhone.
    static func name(machine: String) -> String {
        machine.hasPrefix("iPad") ? "iPad" : "iPhone"
    }

    /// Il modello com'è scritto nel sistema. Non si chiede a `UIDevice`, che
    /// risponde solo sul main actor e su Linux non c'è. Nel Simulatore il
    /// sistema è quello del Mac: il modello sta in una variabile d'ambiente.
    private static var machine: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated
        }
        #if canImport(Darwin)
        var info = utsname()
        guard uname(&info) == 0 else { return "" }
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        #else
        return ""
        #endif
    }
}
