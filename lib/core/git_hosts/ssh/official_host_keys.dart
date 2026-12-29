/// The SSH keys the big services publish as their own, so that the app can
/// tell the real server from one in the middle without asking the person to
/// compare codes. Copied on 2026-12-29 from the page each entry names; a test
/// works out the fingerprints from the keys and compares them with the ones
/// written on the same pages.
library;

import 'known_hosts.dart';
import 'ssh_public_key.dart';

class OfficialHostKeys {
  const OfficialHostKeys({
    required this.page,
    required this.fingerprints,
    this.keys = const [],
  });

  /// Where the service publishes them.
  final String page;

  /// `SHA256:…` of every key it uses.
  final List<String> fingerprints;

  /// The keys themselves, `type base64`. Empty when the service publishes the
  /// fingerprints only: the key is then asked to the server, and checked.
  final List<String> keys;

  bool isTheirs(SshPublicKey key) => fingerprints.contains(key.fingerprint);
}

/// The official keys of [place]; null for every other server.
OfficialHostKeys? officialKeysOf(SshPlace place) =>
    place.port == 22 ? kOfficialHostKeys[place.host] : null;

const kOfficialHostKeys = <String, OfficialHostKeys>{
  'github.com': OfficialHostKeys(
    page:
        'https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints',
    fingerprints: [
      'SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU',
      'SHA256:p2QAMXNIC1TJYWeIOttrVc98/R1BUFWu3/LiyKgUfQM',
      'SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s',
    ],
    keys: [
      'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsa'
          'bgH5C9okWi0dh2l9GKJl',
      'ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlz'
          'dHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrb'
          'o5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg=',
      'ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQowgcQnjshcLrqP'
          'Eiiphnt+VTTvDP6mHBL9j1aNUkY4Ue1gvwnGLVlOhGeYrnZaMgRK6+PKCUXaDbC7qt'
          'bW8gIkhL7aGCsOr/C56SJMy/BCZfxd1nWzAOxSDPgVsmerOBYfNqltV9/hWCqBywIN'
          'IR+5dIg6JTJ72pcEpEjcYgXkE2YEFXV1JHnsKgbLWNlhScqb2UmyRkQyytRLtL+38T'
          'GxkxCflmO+5Z8CSSNY7GidjMIZ7Q4zMjA2n1nGrlTDkzwDCsw+wqFPGQA179cnfGWO'
          'WRVruj16z6XyvxvjJwbz0wQZ75XK5tKSb7FNyeIEs4TT4jk+S4dhPeAUC5y+bDYirY'
          'gM4GC7uEnztnZyaVWQ7B381AK4Qdrwt51ZqExKbQpTUNn+EjqoTwvqNj4kqx5QUCI0'
          'ThS/YkOxJCXmPUWZbhjpCg56i+2aB6CmK2JGhn57K5mj0MNdBXA4/WnwH6XoPWJzK5'
          'Nyu2zB3nAZp+S5hpQs+p1vN1/wsjk=',
    ],
  ),
  'gitlab.com': OfficialHostKeys(
    page: 'https://docs.gitlab.com/user/gitlab_com/#ssh-host-keys-fingerprints',
    fingerprints: [
      'SHA256:eUXGGm1YGsMAS7vkcx6JOJdOGHPem5gQp4taiCfCLB8',
      'SHA256:ROQFvPThGrW4RuWLoL9tq9I9zJ42fK4XywyRtbOz/EQ',
      'SHA256:HbW3g8zUjNSksFbqTiUWPWg2Bq1x8xdGUrliXFzSnUw',
      'SHA256:GPQejtZppT30ZIAkUg/zDhPJ8CDF7Zrn7bBE0EJO+co',
    ],
    keys: [
      'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6tdG4S'
          'Lp1Btn/nOeHHE5UOzRdf',
      'ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQCsj2bNKTBSpIYDEGk9KxsG'
          'h3mySTRgMtXL583qmBpzeQ+jqCMRgBqB98u3z++J1sKlXHWfM9dyhSevkMwSbhoR8X'
          'Iq/U0tCNyokEi/ueaBMCvbcTHhO7FcwzY92WK4Yt0aGROY5qX2UKSeOvuP4D6TPqKF'
          '1onrSzH9bx9XUf2lEdWT/ia1NEKjunUqu1xOB/StKDHMoX4/OKyIzuS0q/T1zOATth'
          'vasJFoPrAjkohTyaDUz2LN5JoH839hViyEG82yB+MjcFV5MU3N1l1QL3cVUCh93xSa'
          'ua1N85qivl+siMkPGbO5xR/En4iEY6K2XPASUEMaieWVNTRCtJ4S8H+9',
      'ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlz'
          'dHAyNTYAAABBBFSMqzJeV9rUzU4kWitGjeR4PWSa29SPqJ1fVkhtj3Hw9xjLVXVYrU'
          '9QlYWrOLXBpQ6KWjbjTDTdDkoohFzgbEY=',
      'ssh-mldsa44-ed25519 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'
          'yHCF9o',
    ],
  ),
  'bitbucket.org': OfficialHostKeys(
    page: 'https://bitbucket.org/site/ssh',
    fingerprints: [
      'SHA256:46OSHA1Rmj8E8ERTC6xkNcmGOw9oFxYr0WF6zWW8l1E',
      'SHA256:FC73VB6C4OQLSCrjEayhMp9UMxS97caD/Yyi2bhW/J0',
      'SHA256:ybgmFkzwOSotHTHLJgHO0QN8L0xErw6vd0VhFA9m3SM',
    ],
    keys: [
      'ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDQeJzhupRu0u0cdegZIa8e'
          '86EG2qOCsIsD1Xw0xSeiPDlCr7kq97NLmMbpKTX6Esc30NuoqEEHCuc7yWtwp8dI76'
          'EEEB1VqY9QJq6vk+aySyboD5QF61I/1WeTwu+deCbgKMGbUijeXhtfbxSxm6JwGrXr'
          'hBdofTsbKRUsrN1WoNgUa8uqN1Vx6WAJw1JHPhglEGGHea6QICwJOAr/6mrui/oB7p'
          'kaWKHj3z7d1IC4KWLtY47elvjbaTlkN04Kc/5LFEirorGYVbt15kAUlqGM65pk6ZBx'
          'taO3+30LVlORZkxOh+LKL/BvbZ/iRNhItLqNyieoQj/uh/7Iv4uyH/cV/0b4WDSd3D'
          'ptigWq84lJubb9t/DnZlrJazxyDCulTmKdOR7vs9gMTo+uoIrPSb8ScTtvw65+odKA'
          'lBj59dhnVp9zd7QUojOpXlL62Aw56U4oO+FALuevvMjiWeavKhJqlR7i5n9srYcrNV'
          '7ttmDw7kf/97P5zauIhxcjX+xHv4M=',
      'ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlz'
          'dHAyNTYAAABBBPIQmuzMBuKdWeF4+a2sjSSpBK0iqitSQ+5BM9KhpexuGt20JpTVM7'
          'u5BDZngncgrqDMbWdxMWWOGtZ9UgbqgZE=',
      'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIazEu89wgQZ4bqs3d63QSMz'
          'YVa0MuJ2e2gKTKqu+UUO',
    ],
  ),
  'codeberg.org': OfficialHostKeys(
    page: 'https://docs.codeberg.org/security/ssh-fingerprint/',
    fingerprints: [
      'SHA256:mIlxA9k46MmM6qdJOdMnAQpzGxF4WIVVL+fj+wZbw0g',
      'SHA256:T9FYDEHELhVkulEKKwge5aVhVTbqCW0MIRwAfpARs/E',
      'SHA256:6QQmYi4ppFS4/+zSZ5S4IU+4sa6rwvQ4PbhCtPEBekQ',
      'SHA256:3PFfeqF2HP1uaeJWdpcWMMRLsNy4TtcU0sdOZuJVgVo',
    ],
  ),
};
