import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import '../../platform/host_os_kind.dart';
import '../../platform/host_shell.dart';
import '../trusted_tools.dart';

/// Chi è questo computer per i telefoni: un certificato autofirmato e la
/// sua impronta, che viaggia nel QR.
///
/// Nessuna CA e nessun dominio: un telefono che ha l'impronta dal QR si
/// fida di questo certificato e di nessun altro, anche su un indirizzo IP
/// che il certificato non nomina. È questo che toglie il token dal chiaro
/// sulla Wi-Fi di casa.
class LinkIdentity {
  final String certPath;
  final String keyPath;
  final List<int> certDer;

  const LinkIdentity({
    required this.certPath,
    required this.keyPath,
    required this.certDer,
  });

  /// SHA-256 del certificato DER, base64url senza padding.
  String get fingerprint => certFingerprint(certDer);

  SecurityContext context() => SecurityContext()
    ..useCertificateChain(certPath)
    ..usePrivateKey(keyPath);
}

/// L'impronta di un certificato: quella nel QR e quella che il telefono
/// calcola sul certificato che il computer gli presenta.
String certFingerprint(List<int> der) =>
    certFingerprintFromDigest(sha256.convert(der).bytes);

/// La forma scritta di un digest SHA-256: base64url senza padding.
String certFingerprintFromDigest(List<int> digest) =>
    base64Url.encode(digest).replaceAll('=', '');

/// Il DER del primo certificato di un PEM, o null.
List<int>? derFromPem(String pem) {
  final match = RegExp(
    r'-----BEGIN CERTIFICATE-----([\s\S]+?)-----END CERTIFICATE-----',
  ).firstMatch(pem);
  if (match == null) return null;
  try {
    return base64.decode(match.group(1)!.replaceAll(RegExp(r'\s'), ''));
  } catch (_) {
    return null;
  }
}

/// The openssl that makes the certificate on [os] (this machine's by
/// default). Linux and macOS ship it in `/usr/bin`. Windows has none of
/// its own: the one of Git for Windows is used, the same install the app
/// already needs for its Bash; with no Git the first candidate is returned,
/// it does not start, and the port stays closed.
String linkOpensslPath({
  HostOs? os,
  Map<String, String>? env,
  bool Function(String path)? exists,
}) {
  os ??= hostOsFrom(Platform.operatingSystem);
  if (os != HostOs.windows) return '/usr/bin/openssl';
  final has = exists ?? (String p) => File(p).existsSync();
  final candidates = windowsOpensslCandidates(env ?? Platform.environment);
  for (final c in candidates) {
    if (has(c)) return c;
  }
  return candidates.first;
}

/// Where Git for Windows keeps openssl, in the order tried: beside each
/// Bash of [windowsBashCandidates], in `usr\bin` and in `mingw64\bin`.
List<String> windowsOpensslCandidates(Map<String, String> env) {
  const bash = r'\bin\bash.exe';
  return [
    for (final b in windowsBashCandidates(env))
      for (final sub in const [r'\usr\bin', r'\mingw64\bin'])
        '${b.substring(0, b.length - bash.length)}$sub\\openssl.exe',
  ];
}

typedef ProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> args);

/// Carica l'identità da [dir], o la crea con openssl la prima volta.
///
/// Null quando non si può (openssl assente, cartella non scrivibile): il
/// chiamante allora non apre la porta, perché un ripiego in chiaro
/// annullerebbe tutto il resto.
Future<LinkIdentity?> loadOrCreateLinkIdentity({
  required String dir,
  ProcessRunner run = Process.run,
  String? openssl,
}) async {
  openssl ??= linkOpensslPath();
  final cert = File('$dir/cert.pem');
  final key = File('$dir/key.pem');
  try {
    if (!cert.existsSync() || !key.existsSync()) {
      await Directory(dir).create(recursive: true);
      final result = await run(openssl, [
        'req',
        '-x509',
        '-newkey',
        'ec',
        '-pkeyopt',
        'ec_paramgen_curve:prime256v1',
        '-nodes',
        '-keyout',
        key.path,
        '-out',
        cert.path,
        '-days',
        '3650',
        '-subj',
        '/CN=BrainiacPlus device link',
      ]);
      if (result.exitCode != 0) return null;
      // La chiave privata è solo di chi usa questo computer.
      final chmod = trustedTool('chmod');
      if (chmod != null) await run(chmod, ['600', key.path]);
    }
    final der = derFromPem(await cert.readAsString());
    if (der == null) return null;
    return LinkIdentity(certPath: cert.path, keyPath: key.path, certDer: der);
  } catch (_) {
    return null;
  }
}
