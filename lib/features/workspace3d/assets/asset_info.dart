/// Una voce della libreria dei modelli: come si chiama, quando è entrato,
/// quanto è grande. Il file vero è `assets/<id>.glb`, dove [AssetInfo.id] è
/// l'impronta sha256 dei suoi byte.
library;

import '../math/vec3.dart';

final _sha256 = RegExp(r'^[0-9a-f]{64}$');
final _control = RegExp(r'[\u0000-\u001F\u007F]');

bool isAssetId(String id) => _sha256.hasMatch(id);

/// Un nome leggibile da quello del file scelto: senza cartella né
/// estensione, senza caratteri di controllo, al massimo 60 caratteri.
String assetNameFrom(String fileName) {
  var name = fileName.split(RegExp(r'[\\/]')).last;
  final dot = name.lastIndexOf('.');
  if (dot > 0) name = name.substring(0, dot);
  name = name.replaceAll(_control, ' ').replaceAll(RegExp(r'[_]+'), ' ').trim();
  if (name.length > 60) name = name.substring(0, 60).trimRight();
  return name.isEmpty ? 'Modello' : name;
}

class AssetInfo {
  final String id;
  final String name;
  final int triangles;
  final Vec3 size;
  final DateTime? importedAt;

  const AssetInfo({
    required this.id,
    required this.name,
    this.triangles = 0,
    this.size = Vec3.zero,
    this.importedAt,
  });

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'triangles': triangles,
    'size': [size.x, size.y, size.z],
    if (importedAt != null) 'importedAt': importedAt!.toUtc().toIso8601String(),
  };

  /// Una voce del manifest; null se non va (la si salta, il file resta).
  static AssetInfo? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], name = json['name'], tris = json['triangles'];
    final size = json['size'], at = json['importedAt'];
    if (id is! String || !isAssetId(id) || name is! String) return null;
    Vec3 s = Vec3.zero;
    if (size is List && size.length == 3 && size.every((e) => e is num)) {
      s = Vec3(
        (size[0] as num).toDouble(),
        (size[1] as num).toDouble(),
        (size[2] as num).toDouble(),
      );
      if (!s.isFinite) s = Vec3.zero;
    }
    return AssetInfo(
      id: id,
      name: assetNameFrom(name),
      triangles: tris is int && tris >= 0 ? tris : 0,
      size: s,
      importedAt: at is String ? DateTime.tryParse(at) : null,
    );
  }
}

/// Com'è andata la lettura della libreria.
class AssetLoad {
  final List<AssetInfo> assets;
  final List<String> notices;

  const AssetLoad(this.assets, {this.notices = const []});
}
