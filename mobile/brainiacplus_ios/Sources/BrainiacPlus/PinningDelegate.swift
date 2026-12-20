// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import CryptoKit
import Foundation
import Security

/// Si fida di un solo certificato: quello la cui impronta (SHA-256 del DER,
/// base64url) è nel QR o è stata salvata all'appaiamento. Nessuna CA,
/// nessun controllo del nome: il computer è raggiunto per IP e il suo
/// certificato è autofirmato, vale l'impronta.
///
/// Con `expected` assegnata, un certificato diverso chiude il TLS prima di
/// qualunque messaggio: invito e token non partono. Il rifiuto si ricorda
/// in `state`, così il chiamante può dire «non è il computer del QR»
/// invece di «non raggiungibile».
///
/// Con `expected` nil — solo l'appaiamento scritto a mano, che non ha
/// un'impronta da confrontare — accetta il certificato e ne ricorda
/// l'impronta (fiducia al primo uso, come Android): dopo `paired` diventa
/// quella salvata, e da lì in poi ogni trasmissione la pretende.
///
/// Una istanza per connessione (vedi `LinkClient.open`).
final class PinningDelegate: NSObject, URLSessionDelegate, Sendable {
    let expected: String?
    let state = PinState()

    init(expected: String?) {
        self.expected = expected
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            // Il computer non chiede altro (niente certificati client, niente
            // password HTTP): il resto segue la strada normale.
            completionHandler(.performDefaultHandling, nil)
            return
        }
        guard let trust = challenge.protectionSpace.serverTrust,
              let leaf = Self.leafCertificate(of: trust)
        else {
            if expected != nil { state.markMismatch() }
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        let der = SecCertificateCopyData(leaf) as Data
        let digest = Array(SHA256.hash(data: der))

        guard let expected else {
            // Fiducia al primo uso: si accetta e si ricorda chi era.
            state.record(Fingerprint.encode(digest: digest))
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        if Fingerprint.matches(digest: digest, expected: expected) {
            // Niente SecTrustEvaluate: fallirebbe su un autofirmato, ed è
            // l'impronta a sostituire la catena.
            state.record(expected)
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            state.markMismatch()
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    /// Il certificato foglia: il primo della catena presentata.
    private static func leafCertificate(of trust: SecTrust) -> SecCertificate? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate] else { return nil }
        return chain.first
    }
}

/// Cosa ha visto il delegate, leggibile da qualunque thread: il delegate
/// gira sulla coda di URLSession, il client sul main.
final class PinState: @unchecked Sendable {
    private let lock = NSLock()
    private var mismatch = false
    private var fingerprint: String?

    func markMismatch() {
        lock.withLock { mismatch = true }
    }

    func record(_ seen: String) {
        lock.withLock { fingerprint = seen }
    }

    /// Vero se il certificato presentato non era quello atteso.
    var isMismatch: Bool {
        lock.withLock { mismatch }
    }

    /// L'impronta del certificato accettato, nil se il TLS non è arrivato
    /// fin lì.
    var seenFingerprint: String? {
        lock.withLock { fingerprint }
    }
}
#endif
