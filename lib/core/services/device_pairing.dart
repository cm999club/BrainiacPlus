import 'dart:io';
import 'dart:math';

import 'device_link/linked_device.dart';

/// Letters and digits a person can read off one screen and type on another
/// without hesitating.
///
/// Missing on purpose: `0` and `O`, `1` and `I`, and `L` — whose lowercase
/// is indistinguishable from a one in most fonts, and this code is displayed
/// in one place and typed in another.
///
/// A code is only worth its entropy if it survives being copied by hand; two
/// characters that look alike turn a security control into a source of failed
/// attempts, and failed attempts train people to disable the control. The
/// alphabet is 31 symbols, so eight characters carry just under 40 bits —
/// still far past guessing on a local network.
const pairingAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

/// How many characters a pairing code has.
///
/// Eight characters is just under 40 bits with this alphabet: far past
/// guessing over a local network, and short enough to type without
/// resentment.
const pairingCodeLength = 8;

/// The pairing record from before v2: a name and the v1 code. It is read
/// only to migrate an old settings file into a legacy [LinkedDevice], and
/// since 2026-11-22 that code lets nothing in.
class PairedDevice {
  /// What to call it in the interface: "telefono di Genna". Shown next to
  /// the listening indicator, because "in ascolto" without saying from where
  /// is the one thing that indicator must never be.
  final String name;

  final String code;
  final DateTime pairedAt;

  const PairedDevice({
    required this.name,
    required this.code,
    required this.pairedAt,
  });

  Map<String, dynamic> toJson() => {
    'name': name,
    'code': code,
    'pairedAt': pairedAt.toIso8601String(),
  };

  static PairedDevice? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final code = json['code']?.toString() ?? '';
    final name = json['name']?.toString() ?? '';
    // A record without a code pairs nothing. Returning it anyway would put a
    // device name in the interface next to no actual permission.
    if (code.isEmpty || name.isEmpty) return null;
    return PairedDevice(
      name: name,
      code: code,
      pairedAt:
          DateTime.tryParse(json['pairedAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// Generates a pairing code.
///
/// [random] is injectable for tests only. The default is [Random.secure] and
/// must stay that way: a code derived from the clock is guessable by anyone
/// who knows roughly when you pressed the button, which on a local network is
/// everyone who can see the traffic.
String generatePairingCode({Random? random, int length = pairingCodeLength}) {
  final rng = random ?? Random.secure();
  final buffer = StringBuffer();
  for (var i = 0; i < length; i++) {
    buffer.write(pairingAlphabet[rng.nextInt(pairingAlphabet.length)]);
  }
  return buffer.toString();
}

/// Cleans up a code as typed: case, spaces and the dashes people add to
/// break it up are all noise around the same secret.
String normalizePairingCode(String input) =>
    input.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

/// Compares two codes without leaking where they start to differ.
///
/// A `==` on strings returns as soon as it finds a mismatch, and the time it
/// took says how long the correct prefix was. Over enough attempts that
/// recovers the code one character at a time. This looks at every character
/// regardless, and folds the length difference into the result rather than
/// returning early on it.
bool pairingCodesMatch(String a, String b) {
  final left = normalizePairingCode(a);
  final right = normalizePairingCode(b);

  // An empty code pairs nothing: without this, a device that sent no code at
  // all would match a desktop that had not generated one.
  if (left.isEmpty || right.isEmpty) return false;

  var difference = left.length ^ right.length;
  final length = left.length < right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    difference |= left.codeUnitAt(i) ^ right.codeUnitAt(i);
  }
  return difference == 0;
}

/// Groups a code for display: `ABCD-2345` reads back more reliably than
/// eight characters in a row.
String formatPairingCode(String code, {int groupSize = 4}) {
  final clean = normalizePairingCode(code);
  final groups = <String>[];
  for (var i = 0; i < clean.length; i += groupSize) {
    groups.add(
      clean.substring(
        i,
        i + groupSize > clean.length ? clean.length : i + groupSize,
      ),
    );
  }
  return groups.join('-');
}

/// Which microphone the assistant listens through.
enum MicSource {
  /// A microphone attached to this machine.
  local,

  /// A paired phone, over the local network.
  phone;

  String get label => switch (this) {
    MicSource.local => 'Microfono locale',
    MicSource.phone => 'Telefono',
  };

  static MicSource? byName(String? name) {
    for (final s in values) {
      if (s.name == name) return s;
    }
    return null;
  }
}

/// Whether to listen through the network instead of the local microphone.
///
/// Both conditions are needed: a choice AND a linked device that can still
/// connect. Selecting the phone and then unpairing it would otherwise leave
/// the app listening on a receiver that refuses every connection — an ear
/// that is on and deaf, which is the state this codebase keeps working to
/// make impossible. A legacy row alone is that receiver too: since
/// 2026-11-22 the desktop refuses its v1 code.
bool shouldUseNetworkMic(MicSource source, List<LinkedDevice> linkedDevices) =>
    source == MicSource.phone && linkedDevices.linkable.isNotEmpty;

/// Da dove il telefono può raggiungere questo computer.
enum ReachKind {
  /// Indirizzo della tailnet (Tailscale/WireGuard): funziona da qualunque
  /// rete al mondo, cifrato end-to-end, senza aprire niente sul router.
  tailnet,

  /// Indirizzo della rete locale: funziona solo sotto lo stesso Wi-Fi.
  lan,
}

/// Un indirizzo raggiungibile e la verità su fin dove arriva.
class ReachableAddress {
  final String address;
  final ReachKind kind;

  const ReachableAddress(this.address, this.kind);

  /// Come dirlo a una persona, senza promettere più di quel che è.
  String get label => switch (kind) {
    ReachKind.tailnet => 'Raggiungibile ovunque (Tailscale)',
    ReachKind.lan => 'Solo sulla rete di casa',
  };
}

/// True per gli indirizzi della tailnet: il range CGNAT 100.64.0.0/10 che
/// Tailscale assegna ai nodi.
///
/// Pura e testabile perché è la differenza tra «funziona dal treno» e
/// «funziona solo dal divano», e non voglio scoprirla sul campo.
bool isTailnetAddress(String address) {
  // Un nome MagicDNS (pc.tailxxxx.ts.net) passa dalla tailnet come il suo 100.x.
  if (address.toLowerCase().endsWith('.ts.net')) return true;
  final parts = address.split('.');
  if (parts.length != 4) return false;
  final first = int.tryParse(parts[0]);
  final second = int.tryParse(parts[1]);
  if (first != 100 || second == null) return false;
  return second >= 64 && second <= 127;
}

/// Tutti i modi in cui il telefono può arrivare qui, il più utile per primo:
/// la tailnet batte la rete di casa perché funziona anche fuori casa.
Future<List<ReachableAddress>> reachableAddresses({
  Future<List<NetworkInterface>> Function()? list,
}) async {
  final found = <ReachableAddress>[];
  try {
    final interfaces =
        await (list ??
            () => NetworkInterface.list(
              type: InternetAddressType.IPv4,
              includeLoopback: false,
            ))();
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        if (address.isLoopback) continue;
        final tailnet =
            isTailnetAddress(address.address) ||
            interface.name.startsWith('tailscale');
        // I bridge virtuali sono interfacce vere che il telefono non
        // raggiunge: nominarne una manderebbe l'utente a caccia di un
        // numero che non funziona. La tailnet invece è proprio la strada.
        if (!tailnet && _isVirtual(interface.name)) continue;
        found.add(
          ReachableAddress(
            address.address,
            tailnet ? ReachKind.tailnet : ReachKind.lan,
          ),
        );
      }
    }
  } catch (_) {
    // No network stack to ask.
  }
  found.sort((a, b) => a.kind.index.compareTo(b.kind.index));
  return found;
}

bool _isVirtual(String name) =>
    name.startsWith('docker') ||
    name.startsWith('br-') ||
    name.startsWith('veth') ||
    name.startsWith('virbr');
