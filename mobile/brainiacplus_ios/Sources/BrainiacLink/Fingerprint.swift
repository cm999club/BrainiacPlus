import Foundation

/// L'impronta del certificato del computer: SHA-256 del certificato DER,
/// in base64url senza padding (43 caratteri). Il QR la porta in `fp=`; il
/// telefono si fida di quel certificato e di nessun altro (pinning), anche
/// se l'indirizzo è un IP e il certificato non lo nomina.
///
/// Qui c'è solo la parte pura (codifica, validazione, confronto): l'hash
/// del certificato lo fa l'app con CryptoKit, su iOS.
public enum Fingerprint {
    /// Lunghezza di uno SHA-256 in base64url senza padding.
    public static let length = 43

    /// L'impronta se è ben formata (esattamente 43 caratteri di
    /// `[A-Za-z0-9_-]`), altrimenti nil. Stessa regola del desktop: una
    /// stringa malformata vale come assente, mai come «fidati di tutto».
    public static func validated(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let scalars = raw.unicodeScalars
        guard scalars.count == length, scalars.allSatisfy(isAlphabet) else { return nil }
        return raw
    }

    /// Base64url senza padding di un digest.
    public static func encode(digest: [UInt8]) -> String {
        var text = Data(digest).base64EncodedString()
        text = text.replacingOccurrences(of: "+", with: "-")
        text = text.replacingOccurrences(of: "/", with: "_")
        while text.hasSuffix("=") { text.removeLast() }
        return text
    }

    /// Vero se il digest del certificato visto è quello atteso. Il
    /// confronto non si ferma al primo carattere diverso (tempo costante
    /// sulla lunghezza attesa); un'impronta attesa malformata non combacia
    /// mai.
    public static func matches(digest: [UInt8], expected: String) -> Bool {
        guard validated(expected) != nil else { return false }
        let actual = Array(encode(digest: digest).utf8)
        let wanted = Array(expected.utf8)
        guard actual.count == wanted.count else { return false }
        var difference: UInt8 = 0
        for index in 0..<wanted.count {
            difference |= actual[index] ^ wanted[index]
        }
        return difference == 0
    }

    private static func isAlphabet(_ scalar: Unicode.Scalar) -> Bool {
        ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar)
            || ("0"..."9").contains(scalar) || scalar == "-" || scalar == "_"
    }
}
