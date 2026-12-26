import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../platform/user_home.dart';
import '../../services/cloud/cloud_engine_store.dart';
import '../../services/cloud/project_env_store.dart' show replaceFileSafely;
import '../supabase_cloud.dart';

/// Which cloud project each project of the person publishes to:
/// `~/.brainiac/supabase_cloud.json`, written only when the person chooses.
/// Never in the project: an agent or a repository could write another one
/// there, and the next publication would go to it.
class SupabaseCloudStore {
  const SupabaseCloudStore({this.home});

  /// Null = the person's home.
  final String? home;

  static const _schema = 1;

  File get file => File(
    p.join(home ?? userHomeDir() ?? '', '.brainiac', 'supabase_cloud.json'),
  );

  Map<String, Object?> _read() {
    if (!file.existsSync()) return {};
    final json = jsonDecode(file.readAsStringSync());
    if (json is! Map || json['schema'] != _schema || json['projects'] is! Map) {
      throw const FormatException('supabase_cloud.json');
    }
    return {...(json['projects'] as Map).cast<String, Object?>()};
  }

  /// The choice of [projectPath]; null without one, or when the file does
  /// not read.
  CloudProject? read(String projectPath) {
    try {
      return CloudProject.tryParse(
        _read()[CloudEngineStore.keyFor(projectPath)],
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  /// [cloud] for [projectPath]; null forgets it. Throws when the file does
  /// not read (a newer version of the app wrote it) or is not written.
  Future<void> write(String projectPath, CloudProject? cloud) async {
    final all = _read();
    final key = CloudEngineStore.keyFor(projectPath);
    if (cloud == null) {
      all.remove(key);
    } else {
      all[key] = {'ref': cloud.ref, 'name': cloud.name};
    }
    file.parent.createSync(recursive: true);
    await replaceFileSafely(
      file.parent.path,
      p.basename(file.path),
      const JsonEncoder.withIndent(
        '  ',
      ).convert({'schema': _schema, 'projects': all}),
      mode: 0x180,
    );
  }
}
