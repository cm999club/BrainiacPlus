// Where a project's `origin` is (spec 2026-12-29-git-connections §6), read
// from every shape of address git accepts.
import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/git_remote.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  (String, int?, String, bool)? read(String url) {
    final r = GitRemote.tryParse(url);
    return r == null ? null : (r.host, r.port, r.path, r.overSsh);
  }

  test('https, ssh and the short ssh form', () {
    expect(read('https://GitLab.com/a/b/c.git'), (
      'gitlab.com',
      null,
      'a/b/c',
      false,
    ));
    expect(read('https://git.example.com:8443/a/b/'), (
      'git.example.com',
      8443,
      'a/b',
      false,
    ));
    expect(read('git@gitlab.com:a/b.git'), ('gitlab.com', null, 'a/b', true));
    expect(read('ssh://git@git.example.com:2222/a/b.git'), (
      'git.example.com',
      null,
      'a/b',
      true,
    ));
    expect(read('git@git.example.com:/a/b.git')!.$3, 'a/b');
  });

  test('ssh over port 443 is still the same service', () {
    expect(read('ssh://git@altssh.gitlab.com:443/a/b.git')!.$1, 'gitlab.com');
    expect(read('ssh://git@ssh.github.com:443/a/b.git')!.$1, 'github.com');
    expect(read('git@altssh.bitbucket.org:a/b.git')!.$1, 'bitbucket.org');
  });

  test('a password in the address is not kept', () {
    final r = GitRemote.tryParse('https://ada:s3cret@git.example.com/a/b.git')!;
    expect('${r.host} ${r.path} ${r.server}', isNot(contains('s3cret')));
    expect(r.path, 'a/b');
  });

  test('a folder is no server, on any system', () {
    for (final folder in [
      '/srv/git/app.git',
      '../app.git',
      r'C:\git\app.git',
      'C:/git/app.git',
      'file:///srv/git/app.git',
      '',
      'ext::sh -c id',
    ]) {
      expect(GitRemote.tryParse(folder), isNull, reason: folder);
    }
  });

  test('http is read, and never on a server', () {
    final r = GitRemote.tryParse('http://git.example.com/a/b')!;
    expect(r.encrypted, isFalse);
    expect(r.pathOn(GitServer.parse('git.example.com')), isNull);
  });

  test('where it is on a server: same host, same port, same folder', () {
    String? on(String url, String server) =>
        GitRemote.tryParse(url)!.pathOn(GitServer.parse(server));
    expect(on('https://git.example.com/a/b.git', 'git.example.com'), 'a/b');
    expect(on('https://git.example.com:8443/a/b', 'git.example.com'), isNull);
    expect(
      on('https://git.example.com:8443/a/b', 'https://git.example.com:8443'),
      'a/b',
    );
    expect(on('https://example.com/lab/a/b', 'example.com/lab'), 'a/b');
    expect(on('https://example.com/a/b', 'example.com/lab'), isNull);
    expect(on('https://example.com/lab', 'example.com/lab'), isNull);
    // ssh addresses carry neither the page's port nor its folder.
    expect(
      on('ssh://git@git.example.com:2222/a/b', 'https://git.example.com:8443'),
      'a/b',
    );
    expect(on('git@example.com:a/b.git', 'example.com/lab'), 'a/b');
    expect(on('git@evil.example.com:a/b.git', 'example.com'), isNull);
  });

  test('the server its address names', () {
    expect(
      GitRemote.tryParse('https://git.example.com:8443/a/b')!.server,
      GitServer.parse('https://git.example.com:8443'),
    );
    expect(
      GitRemote.tryParse('git@git.example.com:a/b')!.server,
      GitServer.parse('git.example.com'),
    );
  });
}
