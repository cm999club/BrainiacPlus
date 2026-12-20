import '../models/run_tone.dart';
import 'vault_recap.dart';
import 'vault_run_note.dart';
import 'vault_text.dart';

// The vault's Bases views (F6 spec §5, D13, D17). Pure Dart (D20).
//
// Obsidian rewrites a `.base` when one of its views closes, unless the
// bytes are already the ones it would write: `yaml.stringify(config,
// {nullStr: "", lineWidth: 0})` of the configuration it serialises — block
// maps and lists, a list two spaces in from its key, expressions bare,
// the file's keys in the order filters · formulas · summaries · properties
// · views and each view's in the order type · name · filters · groupBy ·
// groupOrder · order · sort · limit · summaries (1.14.4 bundle,
// `getSerializable` and the view's `serialize`). The trees below are in
// those orders and [baseYaml] writes them that way; the tests compare the
// three files with what Obsidian itself wrote back in a scratch instance.
//
// «Per stato» groups by a formula, so the kanban is read only (dragging a
// card would otherwise rewrite a note), and its columns are the five tones,
// all listed in `groupOrder`: a value not listed would have no column, a
// listed one has its column even when empty (D13).

/// The runs' view file.
const String runsBaseName = 'Esecuzioni';

/// The files' view file.
const String codeBaseName = 'Codice toccato';

/// The days' view file.
const String recapsBaseName = 'Riepiloghi';

/// The view of [runsBaseName] the index embeds (§4.5).
const String toLookAtViewName = 'Da guardare';

/// The views another note embeds, by file and view: narrow, at most four
/// columns, because an embed has the width of a note.
const Set<(String, String)> embeddedBaseViews = {
  (runsBaseName, toLookAtViewName),
};

/// One Bases file of the vault.
class VaultBase {
  const VaultBase(this.name, this.text);

  /// Its name, without the extension: unique at the vault's root (§1.4).
  final String name;

  /// Its text, as Obsidian writes it.
  final String text;

  /// Where it is in the vault, before any rename (D6).
  String get path => '$name.base';

  /// The manifest's source (§8.1).
  String get source => 'base:$name';
}

/// The column of the kanban «Per stato» of each tone, in the order of the
/// columns: the recap's word for one run of that tone.
final List<(RunTone, String)> runToneColumns = [
  for (final (tone, _, one, _) in runToneCounts) (tone, one),
];

/// The formula `stato`: a run's column from its `tono` (D13). The last
/// column is what any other value gives.
String _statoFormula() {
  final columns = runToneColumns;
  var expr = '"${columns.last.$2}"';
  for (final (tone, column) in columns.reversed.skip(1)) {
    expr = 'if(tono == "${runToneWords[tone]}", "$column", $expr)';
  }
  return expr;
}

/// `{displayName: [name]}`, a column's header.
Map<String, Object> _shown(String name) => {'displayName': name};

const String _energyName = 'Energia GPU (Wh, massimo)';

Map<String, Object> _ascending(String property) => {
  'property': property,
  'direction': 'ASC',
};

Map<String, Object> _descending(String property) => {
  'property': property,
  'direction': 'DESC',
};

/// `Esecuzioni.base` (§5): every run, the kanban «Per stato», what to look
/// at, the runs stopped from outside by day, the last 7 days, by project.
Map<String, Object> _runsTree() => {
  'filters': {
    'and': ['file.inFolder("esecuzioni")', 'tipo == "esecuzione"'],
  },
  'formulas': {
    'stato': _statoFormula(),
    'minuti': '(durata_s / 60).round(1)',
    'giorno': 'inizio.format("YYYY-MM-DD")',
  },
  'properties': {
    'file.name': _shown('Esecuzione'),
    'note.progetto': _shown('Progetto'),
    'note.inizio': _shown('Inizio'),
    'note.esito': _shown('Esito'),
    'note.motivo': _shown('Motivo'),
    'note.file_scritti': _shown('File scritti'),
    'note.token_out': _shown('Token in uscita'),
    'note.energia_gpu_wh': _shown(_energyName),
    'formula.stato': _shown('Stato'),
    'formula.minuti': _shown('Minuti'),
    'formula.giorno': _shown('Giorno'),
  },
  'views': [
    {
      'type': 'table',
      'name': 'Tutte',
      'order': [
        'file.name',
        'progetto',
        'inizio',
        'esito',
        'motivo',
        'formula.minuti',
        'file_scritti',
        'token_out',
        'energia_gpu_wh',
      ],
      'sort': [_descending('inizio')],
      'summaries': {'token_out': 'Sum', 'energia_gpu_wh': 'Sum'},
    },
    {
      'type': 'kanban',
      'name': 'Per stato',
      'groupBy': _ascending('formula.stato'),
      'groupOrder': [for (final (_, column) in runToneColumns) column],
      'order': ['file.name', 'progetto', 'motivo'],
    },
    {
      'type': 'table',
      'name': toLookAtViewName,
      'filters': {
        'or': [
          'tono == "${runToneWords[RunTone.failed]}"',
          'tono == "${runToneWords[RunTone.attention]}"',
          'tono == "${runToneWords[RunTone.external]}" && file_scritti > 0',
        ],
      },
      'order': ['file.name', 'progetto', 'esito', 'motivo'],
      'sort': [_descending('fine')],
    },
    {
      'type': 'table',
      'name': 'Fermate da fuori',
      'filters': {
        'and': ['tono == "${runToneWords[RunTone.external]}"'],
      },
      'groupBy': _descending('formula.giorno'),
      'order': ['file.name', 'progetto', 'motivo', 'file_scritti'],
    },
    {
      'type': 'table',
      'name': 'Ultimi 7 giorni',
      'filters': {
        'and': ['inizio >= today() - "7d"'],
      },
      'order': ['file.name', 'progetto', 'esito', 'motivo'],
      'sort': [_descending('inizio')],
    },
    {
      'type': 'table',
      'name': 'Per progetto',
      'groupBy': _ascending('progetto'),
      'order': ['file.name', 'inizio', 'esito'],
    },
  ],
};

/// `Codice toccato.base` (§5): the files the runs wrote, the ones most
/// depended on, all the code in the vault.
Map<String, Object> _codeTree() => {
  'filters': {
    'and': ['file.inFolder("codice")', 'tipo == "file"'],
  },
  'properties': {
    'file.name': _shown('File'),
    'note.progetto': _shown('Progetto'),
    'note.percorso': _shown('Percorso'),
    'note.genere': _shown('Genere'),
    'note.esecuzioni': _shown('Esecuzioni'),
    'note.ultimo_esito': _shown('Ultimo esito'),
    'note.ultima_scrittura': _shown('Ultima scrittura'),
    'note.importato_da': _shown('Importato da'),
    'note.dipendenti': _shown('Dipendenti'),
  },
  'views': [
    {
      'type': 'table',
      'name': 'Toccati dalle esecuzioni',
      'filters': {
        'and': ['esecuzioni > 0'],
      },
      'groupBy': _ascending('progetto'),
      'order': [
        'file.name',
        'percorso',
        'esecuzioni',
        'ultimo_esito',
        'ultima_scrittura',
        'dipendenti',
      ],
      'sort': [_descending('ultima_scrittura')],
    },
    {
      'type': 'table',
      'name': 'Più dipendenti',
      'order': ['file.name', 'progetto', 'dipendenti', 'importato_da'],
      'sort': [_descending('dipendenti')],
      'limit': 50,
    },
    {
      'type': 'table',
      'name': 'Tutto il codice',
      'groupBy': _ascending('progetto'),
      'order': ['file.name', 'percorso', 'genere', 'esecuzioni', 'dipendenti'],
      'sort': [_ascending('percorso')],
    },
  ],
};

/// `Riepiloghi.base` (§5): one row per day, the most recent first, and
/// the sums at the bottom.
Map<String, Object> _recapsTree() => {
  'filters': {
    'and': ['file.inFolder("riepiloghi")', 'tipo == "riepilogo"'],
  },
  'properties': {
    'file.name': _shown('Giorno'),
    'note.esecuzioni': _shown('Esecuzioni'),
    'note.da_guardare': _shown('Da guardare'),
    'note.fallite': _shown('Fallite'),
    'note.fermate_da_fuori': _shown('Fermate da fuori'),
    'note.token_out': _shown('Token in uscita'),
    'note.energia_gpu_wh': _shown(_energyName),
  },
  'views': [
    {
      'type': 'table',
      'name': 'Giorni',
      'order': [
        'file.name',
        'esecuzioni',
        'da_guardare',
        'fallite',
        'fermate_da_fuori',
        'token_out',
        'energia_gpu_wh',
      ],
      'sort': [_descending('giorno')],
      'summaries': {
        'esecuzioni': 'Sum',
        'da_guardare': 'Sum',
        'fallite': 'Sum',
        'fermate_da_fuori': 'Sum',
        'token_out': 'Sum',
        'energia_gpu_wh': 'Sum',
      },
    },
  ],
};

/// The configuration of each Bases file, by name, in the order the plan
/// writes them: what [baseYaml] serialises.
Map<String, Map<String, Object>> vaultBaseTrees() => {
  runsBaseName: _runsTree(),
  codeBaseName: _codeTree(),
  recapsBaseName: _recapsTree(),
};

/// The three Bases files of the vault, as Obsidian writes them.
final List<VaultBase> vaultBases = List.unmodifiable([
  for (final MapEntry(key: name, value: tree) in vaultBaseTrees().entries)
    VaultBase(name, baseYaml(tree)),
]);

/// [tree] as Obsidian's YAML library writes it with `lineWidth: 0`: block
/// maps two spaces in; a list under a key two spaces in from the key, a
/// map in a list with its first key after the `- `; scalars as
/// [yamlValue] writes them. Empty maps and lists are not in a Bases file
/// the app writes.
String baseYaml(Map<String, Object> tree) {
  final out = StringBuffer();
  _writeMap(out, tree, 0, inlineFirst: false);
  return out.toString();
}

void _writeMap(
  StringBuffer out,
  Map<String, Object> map,
  int indent, {
  required bool inlineFirst,
}) {
  if (map.isEmpty) throw ArgumentError('an empty map');
  var first = true;
  for (final MapEntry(:key, :value) in map.entries) {
    if (!(first && inlineFirst)) out.write(' ' * indent);
    first = false;
    out.write('${yamlValue(key)}:');
    _writeValue(out, value, indent);
  }
}

void _writeValue(StringBuffer out, Object value, int indent) {
  switch (value) {
    case final Map<String, Object> map:
      out.write('\n');
      _writeMap(out, map, indent + 2, inlineFirst: false);
    case final List<Object> list:
      if (list.isEmpty) throw ArgumentError('an empty list');
      out.write('\n');
      for (final item in list) {
        out.write('${' ' * (indent + 2)}- ');
        if (item is Map<String, Object>) {
          _writeMap(out, item, indent + 4, inlineFirst: true);
        } else {
          out.write('${yamlValue(item)}\n');
        }
      }
    default:
      out.write(' ${yamlValue(value)}\n');
  }
}
