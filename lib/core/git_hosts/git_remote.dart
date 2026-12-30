/// The address of a repository as git keeps it (`origin`), read without its
/// secrets. Pure Dart.
library;

import 'git_host.dart';

class GitRemote {
  const GitRemote({
    required this.host,
    required this.path,
    this.port,
    this.overSsh = false,
    this.encrypted = true,
  });

  /// In lower case, without user, password or port.
  final String host;

  /// The port of an https address, when it is not 443. Over ssh the port is
  /// ssh's and says nothing of the server's page: it is left out.
  final int? port;

  /// Without the first slash and without `.git`.
  final String path;

  /// `origin` goes over ssh: a push uses the person's key, not a token.
  final bool overSsh;

  /// False for `http://`: a token never goes there.
  final bool encrypted;

  /// Reads `https://…`, `ssh://…` and `git@host:path`; null for a folder and
  /// for anything else. A password in the address is dropped here.
  static GitRemote? tryParse(String url) {
    final text = url.trim();
    if (text.contains('://')) {
      final uri = Uri.tryParse(text);
      if (uri == null || uri.host.isEmpty) return null;
      final ssh = uri.scheme == 'ssh' || uri.scheme == 'git+ssh';
      if (!ssh && uri.scheme != 'https' && uri.scheme != 'http') return null;
      return GitRemote(
        host: _web(uri.host.toLowerCase()),
        port: !ssh && uri.hasPort && uri.port != 443 ? uri.port : null,
        path: _clean(_decoded(uri.path)),
        overSsh: ssh,
        encrypted: uri.scheme != 'http',
      );
    }
    // One letter before the colon is a Windows drive; two colons are a
    // helper program of git's (`ext::sh …`), never an address.
    final scp = RegExp(
      r'^(?:[^@/\\\s]+@)?([^:/\\\s]{2,}):(?!:)(.*)$',
    ).firstMatch(text);
    return scp == null
        ? null
        : GitRemote(
            host: _web(scp.group(1)!.toLowerCase()),
            path: _clean(scp.group(2)!),
            overSsh: true,
          );
  }

  /// GitLab and GitHub also answer ssh on port 443, under another name.
  static String _web(String host) => switch (host) {
    'altssh.gitlab.com' => 'gitlab.com',
    'ssh.github.com' => 'github.com',
    'altssh.bitbucket.org' => 'bitbucket.org',
    _ => host,
  };

  static String _decoded(String path) {
    try {
      return Uri.decodeComponent(path);
    } on ArgumentError {
      return path;
    }
  }

  static String _clean(String path) => path
      .trim()
      .replaceAll(RegExp(r'^/+|/+$'), '')
      .replaceFirst(RegExp(r'\.git$'), '');

  /// Where the repository is on [server]; null when it is not there. A
  /// server in a folder (`example.com/gitlab`) has the folder in its https
  /// addresses and not in the ssh ones.
  String? pathOn(GitServer server) {
    final base = server.base;
    if (!encrypted || host != base.host || path.isEmpty) return null;
    if (overSsh) return path;
    if (port != (base.hasPort ? base.port : null)) return null;
    if (base.path.isEmpty) return path;
    final folder = '${base.path.substring(1)}/';
    return path.startsWith(folder) && path.length > folder.length
        ? path.substring(folder.length)
        : null;
  }

  /// The server's address, as far as the repository's tells it.
  GitServer? get server {
    try {
      return GitServer.parse(
        overSsh || port == null ? host : 'https://$host:$port',
      );
    } on GitAddressException {
      return null;
    }
  }
}
