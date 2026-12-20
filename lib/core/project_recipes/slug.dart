/// Un nome di progetto reso valido come cartella e come nome di pacchetto:
/// minuscolo, underscore, inizia con una lettera. Vuoto = irrecuperabile.
String slugifyProjectName(String name) {
  var slug = name
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '')
      .replaceAll(RegExp(r'__+'), '_');
  // I toolchain (dart, cargo) rifiutano nomi che iniziano per cifra.
  if (RegExp(r'^[0-9]').hasMatch(slug)) slug = 'p_$slug';
  return slug;
}
