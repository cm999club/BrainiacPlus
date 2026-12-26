// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import Foundation
import Observation
import Security

/// Il collegamento ricordato: il token nel Portachiavi (è la password di
/// questo iPhone verso il computer), tutto il resto in UserDefaults.
@MainActor
@Observable
final class LinkStore {
    private(set) var saved: SavedLink? = nil
    private(set) var deviceName: String

    @ObservationIgnored private let defaults: UserDefaults

    private static let linkKey = "brainiacplus.savedLink"
    private static let nameKey = "brainiacplus.deviceName"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Da iOS 16 `UIDevice.name` dice solo «iPhone»: il nome vero lo
        // sceglie la persona, qui sotto il campo «Nome di questo iPhone».
        self.deviceName = defaults.string(forKey: Self.nameKey) ?? ThisDevice.name

        if let data = defaults.data(forKey: Self.linkKey),
           var link = try? JSONDecoder().decode(SavedLink.self, from: data) {
            link.token = Keychain.readToken()
            saved = link
        }
        PhoneRelay.shared.endpoint = saved?.hasFingerprint == true ? saved?.relay : nil
    }

    func setDeviceName(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        deviceName = trimmed.isEmpty ? ThisDevice.name : String(trimmed.prefix(40))
        defaults.set(deviceName, forKey: Self.nameKey)
    }

    #if DEBUG
    /// Un computer d'esempio per le foto della CI: non si scrive da nessuna
    /// parte.
    func showDemo(_ link: SavedLink) { saved = link }
    #endif

    func save(_ link: SavedLink) {
        saved = link
        PhoneRelay.shared.endpoint = link.hasFingerprint ? link.relay : nil
        if let data = try? JSONEncoder().encode(link.withoutToken) {
            defaults.set(data, forKey: Self.linkKey)
        }
        if let token = link.token, !token.isEmpty {
            Keychain.writeToken(token)
        } else {
            Keychain.deleteToken()
        }
    }

    /// Mette per primo l'indirizzo che ha appena funzionato.
    func prefer(_ address: HostPort) {
        guard var link = saved else { return }
        link.prefer(address)
        save(link)
    }

    /// Dopo `unknownDevice`: il computer non conosce più questo iPhone.
    /// Si tiene l'indirizzo (utile per il prossimo QR), non le credenziali.
    func forgetCredentials() {
        guard var link = saved else { return }
        link.forgetCredentials()
        save(link)
    }

    /// «Scollega questo iPhone»: dimentica tutto.
    func forgetAll() {
        saved = nil
        PhoneRelay.shared.endpoint = nil
        defaults.removeObject(forKey: Self.linkKey)
        Keychain.deleteToken()
    }
}

/// Il token nel Portachiavi, solo su questo dispositivo (niente iCloud,
/// niente backup su un altro telefono).
enum Keychain {
    private static let service = "com.cm999club.brainiacplus"
    private static let account = "link-token"

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func readToken() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func writeToken(_ token: String) {
        let data = Data(token.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func deleteToken() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
#endif
