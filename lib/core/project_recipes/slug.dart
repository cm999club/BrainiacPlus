/// Un nome di progetto reso valido come cartella e come nome di pacchetto:
/// minuscolo, underscore, inizia con una lettera, senza accenti («Caffè» è
/// `caffe`). Vuoto = irrecuperabile.
String slugifyProjectName(String name) {
  var slug = foldAccents(name.trim().toLowerCase())
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '')
      .replaceAll(RegExp(r'__+'), '_');
  // I toolchain (dart, cargo) rifiutano nomi che iniziano per cifra.
  if (RegExp(r'^[0-9]').hasMatch(slug)) slug = 'p_$slug';
  return slug;
}

/// Le lettere accentate di [s] (minuscole) senza accento.
String foldAccents(String s) {
  const from = 'àáâäãèéêëìíîïòóôöõùúûüçñ';
  const to = 'aaaaaeeeeiiiiooooouuuucn';
  final out = StringBuffer();
  for (final ch in s.split('')) {
    final i = from.indexOf(ch);
    out.write(i < 0 ? ch : to[i]);
  }
  return out.toString();
}
