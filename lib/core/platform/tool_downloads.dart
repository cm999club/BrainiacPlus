// Pure Dart: the tools BrainiacPlus brings to a Linux itself, from the
// archive of who makes them, without an administrator. On a Mac and on
// Windows Homebrew and winget have them (Blood is on neither: a Mac gets it
// from here too); on Debian and Ubuntu apt has
// them too old for the projects the app creates (Node, Go, Rust) or not at
// all (uv, Bun, Flutter), and Fedora or Arch have no apt.

import '../setup/setup_files.dart';

/// How the archive is made.
enum ToolArchive {
  tarGz,
  tarXz,

  /// A Python wheel: a zip whose `scripts/` holds the programs.
  wheel,

  /// Rust's own installer: one program that brings the toolchain.
  rustup,
}

/// One tool, at the version BrainiacPlus fixes, with its fingerprint.
class ToolDownload {
  const ToolDownload(
    this.id,
    this.name,
    this.version, {
    required this.archive,
    required this.x64,
    this.arm,
    this.macArm,
    this.programs = const {},
    this.folder,
    this.flat = false,
    this.links = const {},
  });

  final String id;
  final String name;
  final String version;
  final ToolArchive archive;
  final SetupFile x64;

  /// Null where the maker has none for ARM.
  final SetupFile? arm;

  /// For a Mac with Apple silicon, where no package manager has the tool.
  final SetupFile? macArm;

  /// The commands linked in `~/.local/bin`, each with its place in the
  /// unpacked folder.
  final Map<String, String> programs;

  /// A folder of the home the tool wants for itself (Flutter updates itself
  /// where it is); null for the versioned one of [toolFolder].
  final String? folder;

  /// The archive has its files at the top, with no folder around them.
  final bool flat;

  /// The links the tool's own installer leaves in the home, by place, each
  /// with what it points to: for a tool that keeps several versions side by
  /// side and says itself which one is in use.
  final Map<String, String> links;

  SetupFile? fileFor({required bool arm, bool mac = false}) => mac
      ? (arm ? macArm : null)
      : arm
      ? this.arm
      : x64;

  /// Where it goes, relative to the home.
  String get place => folder ?? toolFolder(id, version);

  /// The archive's site, as a person knows it.
  String get site => Uri.parse(x64.url).host;
}

/// Everything the app unpacks for the person, relative to the home.
const kToolsFolder = '.local/share/brainiacplus/tools';

String toolFolder(String id, String version) => '$kToolsFolder/$id-$version';

/// Versions and fingerprints read on 2026-12-28 from the maker's own list
/// (SHASUMS256.txt, go.dev/dl, releases_linux.json, blender-5.3.1.sha256,
/// rustup-init.sha256); Bun's from the npm registry, checked against its
/// SHA-512.
const kToolDownloads = <String, ToolDownload>{
  'node': ToolDownload(
    'node',
    'Node.js',
    '26.15.1',
    archive: ToolArchive.tarGz,
    x64: SetupFile(
      'https://nodejs.org/dist/v26.15.1/node-v26.15.1-linux-x64.tar.gz',
      bytes: 64168271,
      sha256:
          '1866b4e5a0116e006cdffd40c32980429760613406df18fa5e8900efd0a662cd',
    ),
    arm: SetupFile(
      'https://nodejs.org/dist/v26.15.1/node-v26.15.1-linux-arm64.tar.gz',
      bytes: 63387939,
      sha256:
          '445cbe20f8dd106dabd470c81bcb0f7758684dac81dc2b68dffcb8af6de927b5',
    ),
    programs: {'node': 'bin/node', 'npm': 'bin/npm', 'npx': 'bin/npx'},
  ),
  'uv': ToolDownload(
    'uv',
    'uv',
    '0.14.0',
    archive: ToolArchive.wheel,
    x64: kUvLinuxX64,
    arm: kUvLinuxArm,
    programs: {'uv': 'uv', 'uvx': 'uvx'},
  ),
  // «baseline»: also for a processor without AVX2.
  'bun': ToolDownload(
    'bun',
    'Bun',
    '1.5.0',
    archive: ToolArchive.tarGz,
    x64: SetupFile(
      'https://registry.npmjs.org/@oven/bun-linux-x64-baseline/-/'
      'bun-linux-x64-baseline-1.5.0.tgz',
      bytes: 80756487,
      sha256:
          'a0b31e75f53d4793fbdf76a8a3f9a7aba03a00e1857b0829e0f1f566df34973e',
    ),
    arm: SetupFile(
      'https://registry.npmjs.org/@oven/bun-linux-aarch64/-/'
      'bun-linux-aarch64-1.5.0.tgz',
      bytes: 78587166,
      sha256:
          'ede5afe3192cab3d7cfcb808735136e214ee831e062695aeabec5c056aed9a28',
    ),
    // `bunx` is the same program under another name.
    programs: {'bun': 'bin/bun', 'bunx': 'bin/bun'},
  ),
  'go': ToolDownload(
    'go',
    'Go',
    '1.27.5',
    archive: ToolArchive.tarGz,
    x64: SetupFile(
      'https://go.dev/dl/go1.27.5.linux-amd64.tar.gz',
      bytes: 70771336,
      sha256:
          '174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91',
    ),
    arm: SetupFile(
      'https://go.dev/dl/go1.27.5.linux-arm64.tar.gz',
      bytes: 67208130,
      sha256:
          '6646f0fca41f88090aef3ebbfc2b93a80b33c329f16f8a140302809eea0ebbdb',
    ),
    programs: {'go': 'bin/go', 'gofmt': 'bin/gofmt'},
  ),
  // Installs itself in ~/.cargo and ~/.rustup, which the app searches.
  'cargo': ToolDownload(
    'cargo',
    'Rust',
    '1.29.3',
    archive: ToolArchive.rustup,
    folder: '.cargo',
    x64: SetupFile(
      'https://static.rust-lang.org/rustup/archive/1.29.3/'
      'x86_64-unknown-linux-gnu/rustup-init',
      bytes: 21347088,
      sha256:
          'b1c8cb14e30889e7e2999e6b69e62d9e9b9ffc0f4df8180564d306d9680e6c55',
    ),
    arm: SetupFile(
      'https://static.rust-lang.org/rustup/archive/1.29.3/'
      'aarch64-unknown-linux-gnu/rustup-init',
      bytes: 20172120,
      sha256:
          '9f608c142e0e38a78957d0661ba1dfaf0b6fb37184cfaa4b9a0aa57af6184282',
    ),
  ),
  // The version the app itself is built with. None for ARM from Flutter.
  'flutter': ToolDownload(
    'flutter',
    'Flutter',
    '3.50.4',
    archive: ToolArchive.tarXz,
    folder: 'flutter',
    x64: SetupFile(
      'https://storage.googleapis.com/flutter_infra_release/releases/'
      'stable/linux/flutter_linux_3.50.4-stable.tar.xz',
      bytes: 1523115192,
      sha256:
          '42e2c5ae1fb14b1653570b17d5f7b30d11cc3fb412d03e695ef8150bb8abf468',
    ),
  ),
  'blender': ToolDownload(
    'blender',
    'Blender',
    '5.3.1',
    archive: ToolArchive.tarXz,
    x64: SetupFile(
      'https://download.blender.org/release/Blender5.3/'
      'blender-5.3.1-linux-x64.tar.xz',
      bytes: 405880728,
      sha256:
          '32949925325bb85ee4273ea4c05841aa7abad81c5549c1543409f6824bc182fe',
    ),
    programs: {'blender': 'blender'},
  ),
  // The plain archive: the maker's `-stealth` one, made to pass for somebody
  // else's browser, is left out on purpose. Fingerprints from the release's
  // SHA256SUMS, checked against the files on 2026-12-29.
  'obscura': ToolDownload(
    'obscura',
    'Obscura',
    '0.3.0',
    archive: ToolArchive.tarGz,
    flat: true,
    x64: SetupFile(
      'https://github.com/h4ckf0r0day/obscura/releases/download/v0.3.0/'
      'obscura-x86_64-linux.tar.gz',
      bytes: 72801959,
      sha256:
          'ec768f4ebe0148c32985e62114397a86974691e9f0364d14b24057aab4df1bdd',
    ),
    arm: SetupFile(
      'https://github.com/h4ckf0r0day/obscura/releases/download/v0.3.0/'
      'obscura-aarch64-linux.tar.gz',
      bytes: 70671125,
      sha256:
          '36175040350220dcb4b73624b5b056aa975b6fcb4a455f1e58ace0bcf7366082',
    ),
    programs: {'obscura': 'obscura'},
  ),
  // Laid out as its own installer does, so `blood toolchain` finds it and
  // adds the next versions beside this one. Fingerprints of the four
  // archives of the release, computed on 2026-12-30.
  'blood': ToolDownload(
    'blood',
    'Blood',
    '0.0.28',
    archive: ToolArchive.tarGz,
    flat: true,
    folder: '.blood/toolchains/v0.0.28',
    x64: SetupFile(
      'https://github.com/anomalyco/blood/releases/download/v0.0.28/'
      'blood-0.0.28-linux-x86_64.tar.gz',
      bytes: 149681457,
      sha256:
          '6722f48ec0407017595c0539682077132385607710f1657e3766884a6483365b',
    ),
    arm: SetupFile(
      'https://github.com/anomalyco/blood/releases/download/v0.0.28/'
      'blood-0.0.28-linux-arm64.tar.gz',
      bytes: 147749385,
      sha256:
          '657610f36a2c0b04148a651f2f1308f58ef304e11f2991a4b7e0ad2207db1bce',
    ),
    macArm: SetupFile(
      'https://github.com/anomalyco/blood/releases/download/v0.0.28/'
      'blood-0.0.28-macos-arm64.tar.gz',
      bytes: 144471951,
      sha256:
          '67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1',
    ),
    links: {
      '.blood/default': 'toolchains/v0.0.28',
      '.blood/bin/blood': '../default/blood',
      '.blood/bin/blood-dev': '../default/blood-dev',
    },
  ),
};

/// The download that brings [id]: npm comes inside Node, Dart inside
/// Flutter.
ToolDownload? toolDownloadFor(String id) =>
    kToolDownloads[switch (id) {
      'npm' => 'node',
      'dart' => 'flutter',
      _ => id,
    }];
