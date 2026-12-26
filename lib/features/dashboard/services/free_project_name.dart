import 'dart:io';

import '../../../core/project_recipes/slug.dart';

/// The folder name [slug] would get under [root] without colliding:
/// `slug`, else `slug_2`, `slug_3`…
String freeSlug(String root, String slug) {
  if (!Directory('$root/$slug').existsSync()) return slug;
  for (var i = 2; i < 100; i++) {
    if (!Directory('$root/${slug}_$i').existsSync()) return '${slug}_$i';
  }
  return slug;
}

/// [title], or «[title] 2», «[title] 3»… when its folder is already under
/// [root]: a name the app proposes is always one that can be created.
String freeTitle(String root, String title) {
  final slug = slugifyProjectName(title);
  final free = freeSlug(root, slug);
  return free == slug ? title : '$title ${free.substring(slug.length + 1)}';
}
