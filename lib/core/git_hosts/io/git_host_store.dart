/// The accounts of the Git servers besides GitHub, on disk only in
/// `~/.brainiac/git_hosts/accounts.json` (folder 0700, file 0600): never in
/// the settings file, never in a project. The agent's file tools refuse that
/// folder (`isGatewaySecretPath`), its commands do not see it
/// (`RunSandbox.tokenFolderNames`) and its outputs hide the tokens.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../services/private_file.dart';
import '../git_host.dart';

/// The folder under `~/.brainiac` the accounts live in.
const kGitHostsFolder = 'git_hosts';

/// Reads and writes the accounts under [home], one for each server: git asks
/// for a password by server, so two on the same one could not both be used.
class GitHostStore {
  const GitHostStore(this.home);

  final String home;

  File get file =>
      File(p.join(home, '.brainiac', kGitHostsFolder, 'accounts.json'));

  static const _schema = 1;

  /// Every whole account, in the order they were added.
  List<GitHostAccount> read() {
    final all = _json()?['accounts'];
    return [
      if (all is List)
        for (final one in all) ?GitHostAccount.tryFromJson(one),
    ];
  }

  Map<Object?, Object?>? _json() {
    final text = readPrivateFile(file);
    if (text == null) return null;
    try {
      final json = jsonDecode(text);
      return json is Map ? json : null;
    } on FormatException {
      return null;
    }
  }

  /// A newer version of the app wrote the file: what this one does not know
  /// would be lost.
  bool get _newerOnDisk => switch (_json()?['schema']) {
    final int n => n > _schema,
    _ => false,
  };

  GitHostAccount? of(GitServer server) =>
      read().where((a) => a.server.authority == server.authority).firstOrNull;

  /// Adds [account], in the place of the one its server had. False when it
  /// was not written.
  bool put(GitHostAccount account) {
    final all = read();
    final at = all.indexWhere(
      (a) => a.server.authority == account.server.authority,
    );
    at < 0 ? all.add(account) : all[at] = account;
    return _write(all);
  }

  /// Forgets the account of [server]. False when it is still there.
  bool remove(GitServer server) {
    final all = read();
    final left = [
      for (final a in all)
        if (a.server.authority != server.authority) a,
    ];
    if (left.length == all.length) return true;
    return left.isEmpty && !_newerOnDisk
        ? deletePrivateFile(file)
        : _write(left);
  }

  bool _write(List<GitHostAccount> all) =>
      !_newerOnDisk &&
      writePrivateFile(
        file,
        jsonEncode({
          'schema': _schema,
          'accounts': [for (final a in all) a.toJson()],
        }),
      );

  /// Every token, for the scrubbers.
  List<String> secrets() => [
    for (final a in read())
      if (a.token.length >= 8) a.token,
  ];
}
