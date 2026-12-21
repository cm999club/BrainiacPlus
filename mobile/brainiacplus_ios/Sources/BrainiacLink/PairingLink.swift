import Foundation

/// Lo schema dei link di appaiamento: lo stesso del QR Android, così un
/// solo QR sul desktop serve entrambi i telefoni.
public let pairingLinkScheme = "brainiacplus"

/// Lo schema di prima (fino al 2026-12-16), quando questa app si chiamava
/// BrainiacMic: un computer non aggiornato lo scrive ancora, quindi si legge.
public let legacyPairingLinkScheme = "brainiacmic"

/// Gli schemi accettati come link di appaiamento.
public let acceptedPairingLinkSchemes: Set<String> = [pairingLinkScheme, legacyPairingLinkScheme]

/// La porta su cui il desktop ascolta i telefoni, quando nessuno ne dice
/// un'altra.
public let defaultLinkPort = 9465

/// Ripulisce un codice come lo scrive una persona: maiuscole, spazi e
/// trattini sono rumore attorno allo stesso segreto. Stessa regola di
/// `normalizePairingCode` sul desktop.
public func normalizePairingCode(_ input: String) -> String {
    String(input.uppercased().unicodeScalars.filter { scalar in
        ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
    }.map(Character.init))
}

/// Vero per un indirizzo Tailscale (100.64.0.0/10). Serve a dire il motivo
/// giusto quando non si arriva: per un indirizzo della tailnet è quasi
/// sempre «questo telefono non è nella tailnet».
public func isTailnetAddress(_ address: String) -> Bool {
    let parts = address.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 4,
          let first = Int(parts[0]), let second = Int(parts[1]),
          parts[2...].allSatisfy({ Int($0) != nil })
    else { return false }
    return first == 100 && (64...127).contains(second)
}

/// L'indirizzo da nominare quando nessuno di un giro ha risposto: il primo
/// di casa (fuori da 100.64.0.0/10), se c'è, altrimenti il primo. Dopo un
/// collegamento riuscito dalla tailnet `SavedLink.prefer` la mette per
/// prima, e a casa col computer spento il motivo mandava a cercare
/// Tailscale e il QR. Nil solo per una lista vuota. Come Android.
///
/// I segnaposto (punto d'incontro, strada diretta) non sono indirizzi da
/// nominare: si saltano, e restano solo se non c'è altro.
public func unansweredAddress(in addresses: [HostPort]) -> HostPort? {
    let real = addresses.filter { !$0.isMarker }
    return real.first { !isTailnetAddress($0.host) } ?? real.first ?? addresses.first
}

/// Un indirizzo e nient'altro: IPv4, un nome, o IPv6. Il telefono lo mette
/// in `wss://host:porta`, e un URL legge «casa@altro» come l'utente «casa»
/// sul computer «altro»: la conferma mostrava l'indirizzo di casa mentre il
/// collegamento andava all'altro. Lo stesso per «/», «#», «?» e «:».
/// Stessa regola di `_isBareHost` su Android.
///
/// Un IPv4 solo scritto per esteso: il risolutore legge i numeri alla
/// maniera di inet_aton, e «192.168.1.010» (ottale) è 192.168.1.8, «127.1»
/// è 127.0.0.1. La conferma mostrava il proprio computer, l'invito andava
/// a un altro. Un nome la cui ultima etichetta è un numero non è un nome.
func isBareHost(_ host: String) -> Bool {
    isNameOrIPv4(host) || isIPv6Address(host)
}

/// `^[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?$`, solo ASCII, e un IPv4
/// per esteso o un nome che non finisce con un numero.
private func isNameOrIPv4(_ host: String) -> Bool {
    func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
    }
    let scalars = host.unicodeScalars
    guard let first = scalars.first, let last = scalars.last,
          isAlphanumeric(first), isAlphanumeric(last),
          scalars.allSatisfy({ isAlphanumeric($0) || $0 == "." || $0 == "-" })
    else { return false }
    let lastLabel = host.split(separator: ".").last ?? Substring(host)
    return isIPv4Address(Substring(host)) || !isNumberLabel(lastLabel)
}

/// Un'etichetta che il risolutore legge come numero: decimale, ottale
/// (zero davanti) o esadecimale («0x»).
private func isNumberLabel(_ label: Substring) -> Bool {
    let scalars = Array(label.unicodeScalars)
    if scalars.allSatisfy({ ("0"..."9").contains($0) }) { return true }
    return scalars.count >= 2 && scalars[0] == "0" && (scalars[1] == "x" || scalars[1] == "X")
        && scalars.dropFirst(2).allSatisfy { $0.properties.isASCIIHexDigit }
}

/// Otto gruppi esadecimali da 1–4 cifre separati da «:», un solo «::» al
/// posto di uno o più gruppi, e in coda al più un IPv4 (vale due gruppi).
/// Niente zona («%en0») né parentesi.
private func isIPv6Address(_ host: String) -> Bool {
    func groupCount(_ part: String, ipv4Tail: Bool) -> Int? {
        guard !part.isEmpty else { return 0 }
        let groups = part.split(separator: ":", omittingEmptySubsequences: false)
        var count = 0
        for (index, group) in groups.enumerated() {
            if ipv4Tail, index == groups.count - 1, group.contains(".") {
                guard isIPv4Address(group) else { return nil }
                count += 2
            } else {
                let digits = group.unicodeScalars
                guard (1...4).contains(digits.count),
                      digits.allSatisfy({ $0.properties.isASCIIHexDigit })
                else { return nil }
                count += 1
            }
        }
        return count
    }
    let halves = host.components(separatedBy: "::")
    switch halves.count {
    case 1:
        return groupCount(host, ipv4Tail: true) == 8
    case 2:
        guard let head = groupCount(halves[0], ipv4Tail: false),
              let tail = groupCount(halves[1], ipv4Tail: true)
        else { return false }
        return head + tail <= 7
    default:
        return false
    }
}

/// Quattro numeri da 0 a 255 senza zeri davanti: lo stesso indirizzo per
/// chi lo legge e per il risolutore.
private func isIPv4Address(_ text: Substring) -> Bool {
    let octets = text.split(separator: ".", omittingEmptySubsequences: false)
    return octets.count == 4 && octets.allSatisfy { octet in
        (1...3).contains(octet.unicodeScalars.count)
            && octet.unicodeScalars.allSatisfy { ("0"..."9").contains($0) }
            && (octet.count == 1 || octet.first != "0")
            && Int(octet).map { $0 <= 255 } == true
    }
}

/// Un indirizzo del computer: host e porta.
public struct HostPort: Hashable, Codable, Sendable, CustomStringConvertible {
    public let host: String
    public let port: Int

    public init(host: String, port: Int) {
        self.host = host
        self.port = port
    }

    /// `host:port` (IPv6 fra parentesi quadre), come lo scrive il desktop.
    public var description: String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    /// L'URL del WebSocket: sempre cifrato (`wss://`). Il desktop non apre
    /// più una porta in chiaro; il certificato si verifica sull'impronta
    /// del QR, non sul nome.
    public var webSocketURL: URL? {
        URL(string: "wss://\(description)")
    }

    /// Legge `host:porta`, `host` (porta di default) o `[v6]:porta`.
    /// Nil per tutto ciò che non è un indirizzo usabile.
    public static func parse(_ raw: String, defaultPort: Int? = nil) -> HostPort? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        var host: String
        var portText: String?
        if text.hasPrefix("[") {
            guard let close = text.firstIndex(of: "]") else { return nil }
            host = String(text[text.index(after: text.startIndex)..<close])
            let rest = text[text.index(after: close)...]
            if !rest.isEmpty {
                guard rest.hasPrefix(":") else { return nil }
                portText = String(rest.dropFirst())
            }
        } else {
            let parts = text.split(separator: ":", omittingEmptySubsequences: false)
            switch parts.count {
            case 1:
                host = text
            case 2:
                host = String(parts[0])
                portText = String(parts[1])
            default:
                // Un IPv6 nudo è ambiguo con la porta: va fra parentesi.
                return nil
            }
        }
        host = host.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !host.contains(where: { $0 == " " || $0 == "/" }) else {
            return nil
        }

        let port: Int
        if let portText {
            guard let parsed = Int(portText) else { return nil }
            port = parsed
        } else if let defaultPort {
            port = defaultPort
        } else {
            return nil
        }
        guard (1...65535).contains(port) else { return nil }
        return HostPort(host: host, port: port)
    }
}

/// Quello che porta un link di appaiamento.
///
/// v2: `brainiacplus://pair?v=2&host=H&port=P&invite=CODICE&fp=IMPRONTA&alt=ip:porta`
/// (invito monouso; `alt` ripetibile; `fp` l'impronta del certificato del
/// computer). v1: lo stesso con `code=` al posto di `invite=` — quel codice
/// era invito e password insieme.
public struct PairingLink: Equatable, Sendable {
    public let host: String
    public let port: Int

    /// L'invito monouso (v2), normalizzato. Nil in un link v1.
    public let invite: String?

    /// Il codice vecchio (v1), normalizzato. Nil in un link v2.
    public let code: String?

    /// Gli altri indirizzi dello stesso computer, «ip:porta», come li ha
    /// scritti il desktop (già decodificati).
    public let alternates: [String]

    /// L'impronta del certificato del computer (SHA-256 del DER, base64url
    /// senza padding), già validata. Nil se il link non la porta o la porta
    /// malformata: un link così non si segue (`LinkCopy.noFingerprint`).
    public let fingerprint: String?

    /// Il punto d'incontro del computer (`relay` e `room` nel QR), la strada
    /// fuori casa. Nil se il computer non ne ha uno.
    public let relay: RelayEndpoint?

    public init(
        host: String,
        port: Int,
        invite: String?,
        code: String?,
        alternates: [String] = [],
        fingerprint: String? = nil,
        relay: RelayEndpoint? = nil
    ) {
        self.host = host
        self.port = port
        self.invite = invite
        self.code = code
        self.alternates = alternates
        self.fingerprint = Fingerprint.validated(fingerprint)
        self.relay = relay
    }

    public var isLegacy: Bool { invite == nil }

    /// Tutti gli indirizzi da provare, nell'ordine del QR: il QR li porta
    /// tutti, quelli di casa per primi, poi la tailnet. Gli alternativi
    /// malformati, con un host che non è un indirizzo nudo, uguali al
    /// principale o segnaposto si saltano. Il punto d'incontro per ultimo,
    /// e solo con l'impronta: dal relay il telefono riconosce il computer
    /// solo dal certificato. La strada diretta (WebRTC) l'iPhone non la fa.
    public var candidates: [HostPort] {
        var all = [HostPort(host: host, port: port)]
        for alt in alternates {
            guard let address = HostPort.parse(alt), isBareHost(address.host),
                  !address.isMarker, !all.contains(address)
            else { continue }
            all.append(address)
        }
        if relay != nil, fingerprint != nil {
            all.append(relayMarker)
        }
        return all
    }

    /// Nil per tutto ciò che non è un link di appaiamento completo,
    /// compresi gli URL di altre app e i link il cui host non è un
    /// indirizzo nudo (`isBareHost`).
    public static func parse(_ raw: String) -> PairingLink? {
        guard let components = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              acceptedPairingLinkSchemes.contains(components.scheme?.lowercased() ?? "")
        else { return nil }

        let items = components.queryItems ?? []
        func first(_ name: String) -> String? {
            items.first(where: { $0.name == name })?.value
        }

        let host = (first("host") ?? "").trimmingCharacters(in: .whitespaces)
        guard isBareHost(host),
              let port = first("port").flatMap({ Int($0) }),
              (1...65535).contains(port)
        else { return nil }

        let invite = normalizePairingCode(first("invite") ?? "")
        let code = normalizePairingCode(first("code") ?? "")
        let alternates = items.filter { $0.name == "alt" }.compactMap(\.value).filter { !$0.isEmpty }
        let fingerprint = Fingerprint.validated(first("fp"))
        let relay = RelayEndpoint(base: first("relay"), room: first("room"))

        if !invite.isEmpty {
            return PairingLink(
                host: host, port: port, invite: invite, code: nil,
                alternates: alternates, fingerprint: fingerprint, relay: relay
            )
        }
        if !code.isEmpty {
            return PairingLink(
                host: host, port: port, invite: nil, code: code,
                alternates: alternates, fingerprint: fingerprint, relay: relay
            )
        }
        return nil
    }
}
