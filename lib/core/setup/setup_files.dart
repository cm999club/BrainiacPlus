/// The files the first run downloads, each pinned by address, size and
/// SHA-256 (read on 2026-12-28). Pure Dart.
library;

import '../platform/host_os_kind.dart';

/// One file to download and check.
class SetupFile {
  const SetupFile(this.url, {required this.bytes, this.sha256});

  final String url;

  /// 0 when the source does not publish it: only the SHA-256 judges then.
  final int bytes;

  /// Null only for [kDs4Source], which has no fixed version to check.
  final String? sha256;
}

/// Ollama's version for a new machine. Raising it: try it, then change the
/// two SHA-256 below with it.
const kSetupOllamaVersion = '0.40.26';

/// Ollama's official installer for Linux, at the tag of that version.
const kOllamaLinuxScript = SetupFile(
  'https://raw.githubusercontent.com/ollama/ollama/v$kSetupOllamaVersion/'
  'scripts/install.sh',
  bytes: 16010,
  sha256: '7ff5d54b5291233de8b689500e1b4507b489abf5878f349211bbe2e0210f4ca7',
);

/// The app for Mac, the file Homebrew's cask downloads (same SHA-256).
const kOllamaMacZip = SetupFile(
  'https://github.com/ollama/ollama/releases/download/'
  'v$kSetupOllamaVersion/Ollama-darwin.zip',
  bytes: 0,
  sha256: '307d687c55c9272cf3e67ed1cd5b66c8f567c10524e88bbcedccb5bd0fe0e2d6',
);

/// Comfy Desktop 1.4.0 for Apple Silicon, as in Homebrew's cask `comfy`.
const kComfyMacZip = SetupFile(
  'https://download.todesktop.com/241012ess7yxs0e/'
  'Comfy%20Desktop%201.4.0%20-%20Build%202612235e8f4sqz4-arm64-mac.zip',
  bytes: 0,
  sha256: '63275401f65ccf82d181f12c5d1590041bef59ddab6aa9909e9c9b6b0876dbca',
);

const _pypi = 'https://files.pythonhosted.org/packages';

/// uv 0.14.0 for Linux, the same file for the voice and for the person's
/// own uv (`kToolDownloads`).
const kUvLinuxX64 = SetupFile(
  '$_pypi/82/2e/71128f4d8235d7d82560f0c9ab305f26880a2122e4402f464dff7aae14f1/'
  'uv-0.14.0-py3-none-manylinux2014_x86_64.manylinux_2_17_x86_64.whl',
  bytes: 17846710,
  sha256: 'db600d1278ae358b79cad74f956e1e147a9d234303dbf67c2749bb9f0446bb66',
);
const kUvLinuxArm = SetupFile(
  '$_pypi/c0/6d/7b67b9def9b7f3fa40141c2fba461f33e88d3c55f0be90e55c77386b201d/'
  'uv-0.14.0-py3-none-manylinux_2_28_aarch64.whl',
  bytes: 17124948,
  sha256: '48006965143d897c13ea391911db5611305bddbfb87cd3703ee5ffe72515a471',
);

/// uv 0.14.0 (MIT/Apache-2.0), the wheel of PyPI: a zip with one program,
/// which makes the voice's Python environment without an administrator.
/// Null where there is none.
SetupFile? uvWheelFor(HostOs os, {required bool arm}) => switch ((os, arm)) {
  (HostOs.linux, false) => kUvLinuxX64,
  (HostOs.linux, true) => kUvLinuxArm,
  (HostOs.macos, true) => const SetupFile(
    '$_pypi/4f/b6/53273f03693939d28b735d44d37dadd578187efefab8f91e1b3fdfb5dbfe/'
    'uv-0.14.0-py3-none-macosx_11_0_arm64.whl',
    bytes: 14868923,
    sha256: 'facb765f1064d5831935155ff350e181a691aeb57671edac3df03e4fc19c43ee',
  ),
  (HostOs.windows, false) => const SetupFile(
    '$_pypi/bf/58/06a44d31faa6c149eb8ff52b5f8788a1a7ab49a99600d648c49c96d0f53d/'
    'uv-0.14.0-py3-none-win_amd64.whl',
    bytes: 15904029,
    sha256: 'bf2aa77b0798ddc74520593c4a89f37deca603761eec08a792587a934f42ecb3',
  ),
  _ => null,
};

/// whisper's «small» model, where the app already looks for it.
const kWhisperSmall = SetupFile(
  'https://huggingface.co/ggerganov/whisper.cpp/resolve/'
  '5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small.bin',
  bytes: 487601967,
  sha256: '1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b',
);

const _voices =
    'https://huggingface.co/rhasspy/piper-voices/resolve/'
    '6992629d6fdfcf57cbf19cae34e747a532a390f6';

/// piper's voice for the app's [language]: the model and its settings.
({String name, SetupFile onnx, SetupFile json}) piperVoiceFor(
  String language,
) => switch (language) {
  'en' => (
    name: 'en_US-lessac-medium',
    onnx: const SetupFile(
      '$_voices/en/en_US/lessac/medium/en_US-lessac-medium.onnx',
      bytes: 63201294,
      sha256:
          '5efe09e69902187827af646e1a6e9d269dee769f9877d17b16b1b46eeaaf019f',
    ),
    json: const SetupFile(
      '$_voices/en/en_US/lessac/medium/en_US-lessac-medium.onnx.json',
      bytes: 4885,
      sha256:
          'efe19c417bed055f2d69908248c6ba650fa135bc868b0e6abb3da181dab690a0',
    ),
  ),
  'es' => (
    name: 'es_ES-davefx-medium',
    onnx: const SetupFile(
      '$_voices/es/es_ES/davefx/medium/es_ES-davefx-medium.onnx',
      bytes: 63221984,
      sha256:
          'd2c9224e122321aac3c33343957fff4d0f465226cb74c66b0f520ca3f8c0dd07',
    ),
    json: const SetupFile(
      '$_voices/es/es_ES/davefx/medium/es_ES-davefx-medium.onnx.json',
      bytes: 6175,
      sha256:
          '7d82d069eccca0f87963bd23c33166fe1ef6d24a6b231543931bfe692397f256',
    ),
  ),
  'pt' => (
    name: 'pt_BR-faber-medium',
    onnx: const SetupFile(
      '$_voices/pt/pt_BR/faber/medium/pt_BR-faber-medium.onnx',
      bytes: 63221984,
      sha256:
          '75e913eb463db0b6ac7ddf68d3e4c9ac19ace36dc3b710a81039b448352b8ffc',
    ),
    json: const SetupFile(
      '$_voices/pt/pt_BR/faber/medium/pt_BR-faber-medium.onnx.json',
      bytes: 6257,
      sha256:
          '6b6801319e5a70aa4d75c63343515f55d1cd671ecd1ac511586bc16216812261',
    ),
  ),
  'zh' => (
    name: 'zh_CN-huayan-medium',
    onnx: const SetupFile(
      '$_voices/zh/zh_CN/huayan/medium/zh_CN-huayan-medium.onnx',
      bytes: 63201294,
      sha256:
          '9929917bf8cabb26fd528ea44d3a6699c11e87317a14765312420be230be0f3d',
    ),
    json: const SetupFile(
      '$_voices/zh/zh_CN/huayan/medium/zh_CN-huayan-medium.onnx.json',
      bytes: 4822,
      sha256:
          'd521dc45504a8ccc99e325822b35946dd701840bfb07e3dbb31a40929ed6a82b',
    ),
  ),
  _ => (
    name: 'it_IT-paola-medium',
    onnx: const SetupFile(
      '$_voices/it/it_IT/paola/medium/it_IT-paola-medium.onnx',
      bytes: 63221984,
      sha256:
          'f9b8658aa8c01f8280aa88488f6e7643a639b6225a81514c40440a01f6364a20',
    ),
    json: const SetupFile(
      '$_voices/it/it_IT/paola/medium/it_IT-paola-medium.onnx.json',
      bytes: 6114,
      sha256:
          '10e46e8534dd2d4051f1534ba6542f189f854454acea44a6d45ff464a83260fa',
    ),
  ),
};

/// DwarfStar's code as it is today. Its author publishes no versions, so
/// there is nothing to pin: the person is told before it is built.
const kDs4Source = SetupFile(
  'https://github.com/antirez/ds4/archive/refs/heads/main.tar.gz',
  bytes: 0,
);

/// A model the first run gives DS4: the file of its `gguf/` folder, as
/// `download_model.sh` would fetch it, but pinned.
class Ds4SetupModel {
  const Ds4SetupModel({
    required this.label,
    required this.target,
    required this.file,
  });

  final String label;

  /// Its name in `download_model.sh`.
  final String target;
  final SetupFile file;

  String get fileName => file.url.split('/').last;
}

const kDs4DeepSeek = Ds4SetupModel(
  label: 'DeepSeek V4 Flash',
  target: 'ds4f-q2',
  file: SetupFile(
    'https://huggingface.co/antirez/deepseek-v4-gguf/resolve/'
    'f71f23d552d664e523b422157b2befbf74040380/'
    'DeepSeek-V4-Flash-IQ2XXS-w2Q2K-AProjQ8-SExpQ8-OutQ8-chat-v2-'
    'imatrix-0731.gguf',
    bytes: 86720111488,
    sha256: 'ca22ae2f838e14077c22bc1c1417b71b45b5e5a3687bd96c2ac6e17fdb6261c0',
  ),
);

const kDs4Qwen4 = Ds4SetupModel(
  label: 'Qwen4-35B-A3B',
  target: 'qwen4-35b-q4k',
  file: SetupFile(
    'https://huggingface.co/antirez/qwen4-35b-a3b-gguf/resolve/'
    'c62113c65a1619373b5da0e950ad2231e1f8192d/'
    'Qwen4-35B-A3B-Q4_K-Routed-BF16.gguf',
    bytes: 66253568128,
    sha256: '9f4ec1d7a5d00d838ff14ba914076367dd5fa9e58bcb502d0b958de1673ba956',
  ),
);
