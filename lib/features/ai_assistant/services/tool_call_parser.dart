import 'dart:convert';

import '../../../core/services/ollama_service.dart' show NativeToolCall;
import '../mcp/mcp_registry.dart' show McpRegistry;
import '../models/agent_tool_call.dart';

/// Una chiamata letta da una risposta e se il suo blocco si è chiuso: per una
/// risposta tagliata al limite di lunghezza, un blocco chiuso è intero e si
/// esegue, uno aperto è quello tagliato.
typedef ParsedToolBlock = ({AgentToolCall call, bool closed});

/// Extracts executable tool calls from the model's reply.
///
/// The model is instructed to emit one JSON object per ```tool fenced block,
/// e.g. `{"tool": "write_file", "path": "...", "content": "..."}`. A local
/// model, though, routinely produces *invalid* JSON for `write_file` — it drops
/// real (unescaped) newlines and quotes straight into the `content` string
/// because that's how source code looks. Strict `jsonDecode` rejects that, and
/// the fix the model proposed would silently never be written.
///
/// So each block is parsed in two passes: strict JSON first, then a lenient
/// recovery that pulls out `tool` / `path` / `content` / … by hand. Only truly
/// unrecoverable noise is dropped.
class ToolCallParser {
  /// Un blocco ```tool finisce alla sua chiusura ``` — oppure dove Qwen lo
  /// chiude con i tag della sua forma XML (`</parameter>`, `</function>`,
  /// `</tool_call>`), oppure a fine risposta. Prima serviva la chiusura:
  /// Qwen apriva ```tool, scriveva il JSON giusto e chiudeva con i tag XML,
  /// la chiamata spariva e la risposta contava come finale (rete7, M1, M2
  /// e M4: M4 si fermò al terzo passo con «noOp»). Niente `multiLine`:
  /// `(?![\s\S])` è la fine del testo, non della riga.
  static final _blockPattern = RegExp(
    r'```tool[ \t]*\r?\n([\s\S]*?)'
    r'(?:```|</parameter>|</function>|</tool_call>|(?![\s\S]))',
  );

  /// La forma XML che i modelli Qwen emettono per conto loro, anche quando
  /// non gli si annuncia nessuno strumento — è nel loro template di chat:
  ///
  ///     <tool_call>
  ///     <function=run>
  ///     <parameter=command>
  ///     ls -la
  ///     </parameter>
  ///     </function>
  ///     </tool_call>
  ///
  /// Vista davvero in chat, con `<function=Bash>`: un nome che questa app
  /// non ha. Riconoscerla non la rende eseguibile — `typeFromName` scarta
  /// quello che non conosce — ma la toglie dal testo visibile.
  static final _xmlPattern = RegExp(
    r'<tool_call>\s*<function=([A-Za-z0-9_.-]+)>([\s\S]*?)</function>\s*</tool_call>',
    multiLine: true,
  );

  /// Un ibrido delle due forme: il blocco ```tool si apre in JSON col nome
  /// dello strumento (`{"tool":"read_file>`) e prosegue con i parametri in
  /// tag XML (`<parameter=path>…</parameter>`). Visto in rete7, M6: nessuna
  /// delle due forme lo riconosceva, la risposta contava come prosa e la run
  /// si chiudeva dopo 8 passi con «noOp».
  ///
  /// Tra il nome e il primo `<parameter=` solo le forme viste da Qwen —
  /// `>`, `"`, `",` o `"}` — e spazi. Un tratto più largo attraversava i
  /// membri `"path": "…", "content": "…` di un blocco JSON fino a un
  /// `<parameter=` dentro una stringa (il write_file di un file che contiene
  /// quel testo) e prendeva il testo del file per gli argomenti: un'altra
  /// destinazione. Così l'ibrido non passa nemmeno la ``` di un blocco
  /// chiuso per leggere i parametri del blocco dopo.
  static final _hybridPattern = RegExp(
    r'```tool[ \t]*\r?\n\s*\{\s*"tool"\s*:\s*"([A-Za-z0-9_.-]+)'
    r'(?:>|"\s*[,}]?)?\s*,?\s*'
    r'(<parameter=[\s\S]*?)'
    r'(?:</function>|</tool_call>|```|(?![\s\S]))',
  );

  /// I tag con cui Qwen chiude un blocco ```tool al posto della ```
  /// (la forma di M1, M2 e M4), in fondo al corpo.
  static final _xmlClosersPattern = RegExp(
    r'\s*(?:</parameter>\s*)?(?:</function>\s*)?(?:</tool_call>\s*)?$',
  );

  /// L'apertura di un blocco ```tool: è da qui che partono sia l'ibrido sia
  /// il blocco JSON.
  static final _openPattern = RegExp(r'```tool[ \t]*\r?\n');
  static final _xmlParamPattern = RegExp(
    r'<parameter=([A-Za-z0-9_.-]+)>([\s\S]*?)</parameter>',
    multiLine: true,
  );

  bool hasToolCalls(String text) =>
      _hybridPattern.hasMatch(text) ||
      _blockPattern.hasMatch(text) ||
      _xmlPattern.hasMatch(text);

  List<AgentToolCall> parse(String text) => [
    for (final block in parseBlocks(text)) block.call,
  ];

  /// Come [parse], e per ogni chiamata se il suo blocco si è chiuso.
  ///
  /// Chiuso vuol dire: la ``` di chiusura è arrivata (o i tag XML con cui
  /// Qwen chiude il blocco) e il corpo prima di lei è JSON stretto. Una
  /// ``` dentro una stringa JSON (un write_file di un README con un blocco
  /// di codice) ferma il blocco a metà stringa: il corpo non è JSON
  /// valido, e il recupero permissivo ne caverebbe un contenuto troncato.
  /// Per lo stesso motivo non sono mai chiusi l'ibrido e la forma XML: un
  /// `</parameter>` o un `</function>` letterale nel contenuto li
  /// chiuderebbe a metà. Un blocco che arriva alla fine del testo è aperto
  /// anche se il suo JSON è intero: il fence non è arrivato.
  List<ParsedToolBlock> parseBlocks(String text) {
    final calls = <ParsedToolBlock>[];
    // Ogni blocco ```tool nell'ordine in cui arriva. Il testo senza gli
    // ibridi va poi alla forma XML; `next` è dove finisce l'ultimo blocco
    // letto, `from` fin dove il testo è già stato copiato.
    final rest = StringBuffer();
    var from = 0;
    var next = 0;
    for (final open in _openPattern.allMatches(text)) {
      if (open.start < next) continue;
      // JSON valido fino alla sua ``` (o ai tag XML con cui Qwen lo
      // chiude): si legge intero. Un `<parameter=` o un `</parameter>`
      // dentro una stringa (il write_file di un file che contiene quel
      // testo) non ne fanno un ibrido e non lo chiudono a metà.
      final fenced = _fencedBody(text, open.end);
      final json = _jsonCallBody(fenced.body);
      if (json != null) {
        final call = _fromJson(json);
        // La ``` è arrivata, oppure i tag XML con cui Qwen lo chiude.
        final closed = fenced.fence || json != fenced.body;
        if (call != null) calls.add((call: call, closed: closed));
        next = fenced.end;
        continue;
      }
      // L'ibrido prima del blocco JSON, che lo leggerebbe fino al primo
      // </parameter> e non ne caverebbe niente; e fuori dal testo.
      final hybrid = _hybridPattern.matchAsPrefix(text, open.start);
      if (hybrid != null) {
        final params = hybrid.group(2) ?? '';
        final call = _fromParams(hybrid.group(1), params);
        if (call != null) calls.add((call: call, closed: false));
        rest.write(text.substring(from, hybrid.start));
        from = next = hybrid.end;
        continue;
      }
      final match = _blockPattern.matchAsPrefix(text, open.start);
      if (match == null) continue;
      next = match.end;
      final raw = match.group(1)?.trim();
      if (raw == null || raw.isEmpty) continue;

      final call = _fromJson(raw) ?? _lenient(raw);
      final closed = _endsWithCloser(match.group(0)!) && _isJsonCall(raw);
      if (call != null) calls.add((call: call, closed: closed));
    }
    rest.write(text.substring(from));
    for (final call in parseXml(rest.toString())) {
      calls.add((call: call, closed: false));
    }
    return calls;
  }

  /// Un blocco letto fino a un suo terminatore, non fino alla fine del testo.
  static bool _endsWithCloser(String block) => _closerPattern.hasMatch(block);
  static final _closerPattern = RegExp(
    r'(?:```|</parameter>|</function>|</tool_call>)$',
  );

  /// I parametri della forma XML diventano lo stesso JSON che la via
  /// nativa produce, così a valle nessuno sa da dove è arrivata la
  /// chiamata.
  List<AgentToolCall> parseXml(String text) {
    final out = <AgentToolCall>[];
    for (final match in _xmlPattern.allMatches(text)) {
      final name = match.group(1);
      final type = AgentToolCall.typeFromName(name);
      // Un nome che non esiste qui (`Bash`, dai pesi del modello) non si
      // traduce a indovinare: eseguire la cosa sbagliata è peggio che non
      // eseguire.
      if (type == ToolType.unknown) continue;
      final call = _fromParams(name, match.group(2) ?? '');
      if (call != null) out.add(call);
    }
    return out;
  }

  /// Il corpo del blocco ```tool che comincia in [start], fino alla sua
  /// chiusura ``` (o alla fine del testo), dove il blocco finisce e se la
  /// ``` c'era.
  static ({String body, int end, bool fence}) _fencedBody(
    String text,
    int start,
  ) {
    final close = text.indexOf('```', start);
    return close < 0
        ? (body: text.substring(start), end: text.length, fence: false)
        : (body: text.substring(start, close), end: close + 3, fence: true);
  }

  /// [body] come chiamata JSON valida: così com'è, oppure senza i tag XML
  /// con cui Qwen chiude il blocco in fondo. Senza questo, quei tag
  /// rendevano invalido un JSON giusto e il blocco finiva all'ibrido.
  /// Null quando nessuna delle due è JSON valido.
  static String? _jsonCallBody(String body) {
    if (_isJsonCall(body)) return body;
    final bare = body.replaceFirst(_xmlClosersPattern, '');
    return bare != body && _isJsonCall(bare) ? bare : null;
  }

  /// [body] da solo è JSON valido: un oggetto con `tool`.
  static bool _isJsonCall(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map && decoded.containsKey('tool');
    } catch (_) {
      return false;
    }
  }

  /// Lo strumento [name] con i parametri `<parameter=…>` di [params], come
  /// lo stesso JSON che la via nativa produce. Null per un nome che qui non
  /// esiste.
  AgentToolCall? _fromParams(String? name, String params) {
    final type = AgentToolCall.typeFromName(name);
    if (type == ToolType.unknown) return null;
    final args = <String, Object?>{};
    for (final p in _xmlParamPattern.allMatches(params)) {
      final key = p.group(1);
      if (key == null) continue;
      args[key] = p.group(2)?.trim() ?? '';
    }
    final encoded = jsonEncode(args);
    return _nativeStrict(type, encoded) ?? _fieldsFrom(encoded, type);
  }

  /// Converts tool calls the backend reported *natively* (OpenAI `tool_calls`)
  /// into the same [AgentToolCall] the fenced-block path produces, so the
  /// runner downstream cannot tell which transport was used.
  ///
  /// The tool NAME arrives out-of-band (on the call, not inside the JSON), so
  /// unlike [parse] there is nothing to sniff for — but the ARGUMENTS are
  /// still model-written JSON and go wrong in the same ways, which is why the
  /// lenient recovery pass is reused verbatim rather than reimplemented.
  List<AgentToolCall> parseNative(List<NativeToolCall> calls) {
    final out = <AgentToolCall>[];
    for (final call in calls) {
      // MCP tools are namespaced and have server-defined argument schemas, so
      // they bypass the fixed-field mapping entirely: name and raw JSON go
      // through untouched and the registry does the rest.
      if (McpRegistry.handles(call.name)) {
        out.add(
          AgentToolCall(
            tool: ToolType.mcp,
            mcpTool: call.name,
            mcpArguments: call.arguments,
          ),
        );
        continue;
      }
      final type = AgentToolCall.typeFromName(call.name);
      if (type == ToolType.unknown) continue;
      out.add(
        _nativeStrict(type, call.arguments) ??
            _fieldsFrom(call.arguments, type),
      );
    }
    return out;
  }

  /// [call] come blocco ```tool, la forma che [parse] legge. Serve a tenere
  /// nella conversazione le chiamate native: il testo della risposta non le
  /// contiene, e una risposta fatta solo di strumenti lasciava al modello un
  /// turno vuoto seguito da «[OK] Wrote X» — il codice appena scritto
  /// spariva dalla sua vista.
  static String renderBlock(AgentToolCall call) {
    final fields = <String, Object?>{
      'tool': call.tool == ToolType.mcp ? call.mcpTool : _wireName(call.tool),
      'path': call.path,
      'old_text': call.oldText,
      'new_text': call.newText,
      'command': call.command,
      'url': call.url,
      'query': call.query,
      'summary': call.summary,
      'fact': call.fact,
      'field': call.contextField,
      'reason': call.reason,
      'sources': call.sources,
      'instruction': call.instruction,
      'when': call.when,
      'name': call.taskName ?? call.skillName,
      'action': call.action,
      'toolchain': call.toolchain,
      'recipe': call.recipe,
      'root': call.root,
      'apps': call.apps,
      'source': call.source,
      'visibility': call.visibility,
      if (call.server != null) 'server': call.server,
      'start_line': call.startLine,
      'end_line': call.endLine,
      if (call.ref != null) 'ref': call.ref,
      if (call.text != null) 'text': call.text,
      if (call.submit != null) 'submit': call.submit,
      'shape': call.shape,
      'seconds': call.seconds,
      if (call.tool == ToolType.mcp) 'arguments': _jsonOrRaw(call.mcpArguments),
      // Le domande di `ask` tornano com'erano arrivate: la forma breve o
      // `questions`.
      if (call.tool == ToolType.ask) ..._ownFields(call.askJson),
      if (call.tool == ToolType.instagram) ..._ownFields(call.postJson),
      if (call.tool == ToolType.skill)
        'arguments': _jsonOrRaw(call.skillArgsJson),
      // Ultimo, come chiede il prompt: è il campo che il recupero lenient
      // prende fino in fondo.
      'content': call.content,
    }..removeWhere((_, v) => v == null);
    // Tre backtick dentro un contenuto chiuderebbero il blocco a metà:
    // l'escape JSON del backtick è lo stesso carattere per jsonDecode.
    final json = jsonEncode(fields).replaceAll('```', r'\u0060\u0060\u0060');
    return '```tool\n$json\n```';
  }

  /// Il nome che [AgentToolCall.typeFromName] riconosce: writeFile →
  /// write_file.
  static String _wireName(ToolType type) => type == ToolType.room
      ? 'workspace3d'
      : type.name.replaceAllMapped(
          RegExp('[A-Z]'),
          (m) => '_${m[0]!.toLowerCase()}',
        );

  /// I campi di `ask` che servono a `parseAskQuestions`, rimessi in JSON:
  /// le domande non entrano nei campi fissi di [AgentToolCall].
  static String? _askJson(Map decoded) =>
      _keep(decoded, const ['questions', 'question', 'options', 'header']);

  /// I campi che ha solo `instagram`, letti da `InstagramAsk`.
  static String? _postJson(Map decoded) => _keep(decoded, const [
    'account',
    'kind',
    'collaborators',
    'cover_seconds',
    'made_with_ai',
  ]);

  static String? _keep(Map decoded, List<String> keys) {
    final fields = {
      for (final key in keys)
        if (decoded[key] != null) key: decoded[key],
    };
    return fields.isEmpty ? null : jsonEncode(fields);
  }

  /// Gli argomenti di `skill`, se sono un oggetto: rimessi in JSON.
  static String? _skillArgs(Map decoded) {
    final args = decoded['arguments'];
    return args is Map && args.isNotEmpty ? jsonEncode(args) : null;
  }

  static Map<String, Object?> _ownFields(String? json) {
    final decoded = _jsonOrRaw(json);
    return decoded is Map ? Map<String, Object?>.from(decoded) : const {};
  }

  static Object? _jsonOrRaw(String? raw) {
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return raw;
    }
  }

  /// Strict pass for native arguments: well-formed JSON object in, call out.
  AgentToolCall? _nativeStrict(ToolType type, String arguments) {
    final Object? decoded;
    try {
      decoded = jsonDecode(arguments);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    return AgentToolCall(
      tool: type,
      path: decoded['path']?.toString(),
      content: _jsonText(decoded['content']),
      oldText: decoded['old_text']?.toString(),
      newText: decoded['new_text']?.toString(),
      command: decoded['command']?.toString(),
      url: decoded['url']?.toString(),
      query: decoded['query']?.toString(),
      summary: decoded['summary']?.toString(),
      fact: decoded['fact']?.toString(),
      contextField: decoded['field']?.toString(),
      reason: decoded['reason']?.toString(),
      sources: _joinSources(decoded['sources']),
      instruction: decoded['instruction']?.toString(),
      when: decoded['when']?.toString(),
      taskName: decoded['name']?.toString(),
      action: decoded['action']?.toString(),
      toolchain: decoded['toolchain']?.toString(),
      recipe: decoded['recipe']?.toString(),
      root: decoded['root']?.toString(),
      apps: _joinApps(decoded['apps']),
      source: decoded['source']?.toString(),
      visibility: decoded['visibility']?.toString(),
      server: decoded['server']?.toString(),
      startLine: _asInt(decoded['start_line']),
      endLine: _asInt(decoded['end_line']),
      askJson: type == ToolType.ask ? _askJson(decoded) : null,
      skillName: type == ToolType.skill ? decoded['name']?.toString() : null,
      skillArgsJson: type == ToolType.skill ? _skillArgs(decoded) : null,
      ref: decoded['ref']?.toString(),
      text: decoded['text']?.toString(),
      submit: _asBool(decoded['submit']),
      shape: decoded['shape']?.toString(),
      seconds: _asInt(decoded['seconds']),
      postJson: type == ToolType.instagram ? _postJson(decoded) : null,
    );
  }

  /// Strict pass: a well-formed JSON object.
  AgentToolCall? _fromJson(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final type = AgentToolCall.typeFromName(decoded['tool']?.toString());
    if (type == ToolType.unknown) return null;
    return AgentToolCall(
      tool: type,
      path: decoded['path']?.toString(),
      content: _jsonText(decoded['content']),
      oldText: decoded['old_text']?.toString(),
      newText: decoded['new_text']?.toString(),
      command: decoded['command']?.toString(),
      url: decoded['url']?.toString(),
      query: decoded['query']?.toString(),
      summary: decoded['summary']?.toString(),
      fact: decoded['fact']?.toString(),
      contextField: decoded['field']?.toString(),
      reason: decoded['reason']?.toString(),
      sources: _joinSources(decoded['sources']),
      instruction: decoded['instruction']?.toString(),
      when: decoded['when']?.toString(),
      taskName: decoded['name']?.toString(),
      action: decoded['action']?.toString(),
      toolchain: decoded['toolchain']?.toString(),
      recipe: decoded['recipe']?.toString(),
      root: decoded['root']?.toString(),
      apps: _joinApps(decoded['apps']),
      source: decoded['source']?.toString(),
      visibility: decoded['visibility']?.toString(),
      server: decoded['server']?.toString(),
      startLine: _asInt(decoded['start_line']),
      endLine: _asInt(decoded['end_line']),
      askJson: type == ToolType.ask ? _askJson(decoded) : null,
      skillName: type == ToolType.skill ? decoded['name']?.toString() : null,
      skillArgsJson: type == ToolType.skill ? _skillArgs(decoded) : null,
      ref: decoded['ref']?.toString(),
      text: decoded['text']?.toString(),
      submit: _asBool(decoded['submit']),
      shape: decoded['shape']?.toString(),
      seconds: _asInt(decoded['seconds']),
      postJson: type == ToolType.instagram ? _postJson(decoded) : null,
    );
  }

  /// Lenient pass: recover a tool call from JSON the model got slightly wrong —
  /// most importantly a `write_file` whose `content` contains raw newlines or
  /// quotes. Returns null when there isn't even a recognizable `"tool"`.
  AgentToolCall? _lenient(String raw) {
    final toolName = RegExp(r'"tool"\s*:\s*"(\w+)"').firstMatch(raw)?.group(1);
    final type = AgentToolCall.typeFromName(toolName);
    if (type == ToolType.unknown) return null;
    return _fieldsFrom(raw, type);
  }

  /// Recovers a call's fields from JSON the model got slightly wrong, given a
  /// type already determined by the caller. Shared by the fenced-block path
  /// (which sniffs the type out of the JSON) and the native path (which is
  /// handed the type by the backend).
  AgentToolCall _fieldsFrom(String raw, ToolType type) {
    // A caption has newlines and the model writes them raw. With those put
    // right the whole call reads as it was meant.
    if (type == ToolType.instagram) {
      final repaired = _nativeStrict(type, _escapeNewlines(raw));
      if (repaired != null) return repaired;
    }
    // `content` is the hard one: take everything from the first `"content":`
    // up to the trailing `"}` at the end of the block, then unescape. Assumes
    // content is the last field, which is how models emit write_file.
    String? content;
    final contentMatch = RegExp(
      r'"content"\s*:\s*"(.*)"\s*}?\s*$',
      dotAll: true,
    ).firstMatch(raw);
    if (contentMatch != null) content = _unescape(contentMatch.group(1)!);
    // What a post says around its text (a story, made with AI) must not get
    // lost with it: when the text has no sure end nothing of it is read, and
    // a post with no action is refused.
    final post =
        type == ToolType.instagram &&
            content != null &&
            !_postFieldPattern.hasMatch(content)
        ? _beforeContent(raw)
        : const {};

    return AgentToolCall(
      tool: type,
      action: post['action']?.toString(),
      path: _field(raw, 'path'),
      content: content,
      oldText: _field(raw, 'old_text'),
      newText: _field(raw, 'new_text'),
      command: _field(raw, 'command'),
      url: _field(raw, 'url'),
      query: _field(raw, 'query'),
      summary: _field(raw, 'summary'),
      fact: _field(raw, 'fact'),
      contextField: _field(raw, 'field'),
      reason: _field(raw, 'reason'),
      sources: _sourcesField(raw),
      taskName: _field(raw, 'name'),
      skillName: type == ToolType.skill ? _field(raw, 'name') : null,
      startLine: _intField(raw, 'start_line'),
      endLine: _intField(raw, 'end_line'),
      ref: _field(raw, 'ref'),
      text: type == ToolType.browser ? _field(raw, 'text') : null,
      submit: type == ToolType.browser
          ? RegExp(r'"submit"\s*:\s*true').hasMatch(raw)
          : null,
      postJson: _postJson(post),
    );
  }

  /// A field of a post, where only its text should be.
  static final _postFieldPattern = RegExp(
    r'",\s*"(?:action|path|account|kind|collaborators|cover_seconds'
    r'|made_with_ai)"\s*:',
  );

  /// [json] with the raw newlines inside its strings written as `\n`.
  static String _escapeNewlines(String json) =>
      json.replaceAllMapped(RegExp(r'"(?:[^"\\]|\\.)*"'), (m) {
        return m[0]!.replaceAll('\r', '').replaceAll('\n', r'\n');
      });

  /// The fields written before `content`, the one that broke the JSON.
  static Map _beforeContent(String raw) {
    final at = raw.indexOf('"content"');
    if (at < 0) return const {};
    final head = raw.substring(0, at).trimRight();
    final cut = head.endsWith(',') ? head.length - 1 : head.length;
    final decoded = _jsonOrRaw('${head.substring(0, cut)}}');
    return decoded is Map ? decoded : const {};
  }

  /// A field that should be text but arrived as a JSON value: an object or a
  /// list is written back as JSON, not as Dart's `Map.toString` (which is
  /// not JSON, and unreadable to whoever parses it next) — a model that sends
  /// an identity as the object it is, not as an escaped string, still sends
  /// the identity. Anything else is its own `toString()`.
  static String? _jsonText(Object? v) =>
      v is Map || v is List ? jsonEncode(v) : v?.toString();

  /// `apps` as the schema asks (a string), or the list a model may send.
  static String? _joinApps(Object? v) =>
      v is List ? v.map((e) => '$e').join(',') : v?.toString();

  /// `sources` as the model writes it: one string, or a JSON list — joined
  /// by newlines, the form [AgentToolCall.sources] keeps.
  static String? _joinSources(Object? v) =>
      v is List ? v.map((e) => '$e').join('\n') : v?.toString();

  /// The lenient `sources`: a string like any other field, or a list of
  /// strings — the model's JSON is already broken here, but the URLs it read
  /// are worth keeping.
  String? _sourcesField(String raw) {
    final asString = _field(raw, 'sources');
    if (asString != null) return asString;
    final list = RegExp(r'"sources"\s*:\s*\[([^\]]*)\]').firstMatch(raw);
    if (list == null) return null;
    final items = RegExp(
      r'"((?:[^"\\]|\\.)*)"',
    ).allMatches(list.group(1)!).map((m) => _unescape(m.group(1)!));
    return items.isEmpty ? null : items.join('\n');
  }

  /// Un numero di riga come il modello lo scrive: 150 o "150".
  static int? _asInt(Object? v) =>
      v is int ? v : (v is num ? v.toInt() : int.tryParse('${v ?? ''}'.trim()));

  /// Un sì/no di un argomento: il JSON `true`, o la parola «true»/«false».
  static bool? _asBool(Object? v) => v is bool
      ? v
      : switch ('${v ?? ''}'.trim().toLowerCase()) {
          'true' => true,
          'false' => false,
          _ => null,
        };

  /// Il recupero lenient di un campo numerico, con o senza virgolette.
  int? _intField(String raw, String key) {
    final m = RegExp('"$key"\\s*:\\s*"?(\\d+)').firstMatch(raw);
    return m == null ? null : int.parse(m.group(1)!);
  }

  /// Extracts a simple, single-line string field, honoring `\"` escapes.
  String? _field(String raw, String key) {
    final m = RegExp('"$key"\\s*:\\s*"((?:[^"\\\\]|\\\\.)*)"').firstMatch(raw);
    return m == null ? null : _unescape(m.group(1)!);
  }

  /// Turns JSON escape sequences into their characters. Content that used real
  /// newlines already has them (they pass through untouched); content that used
  /// `\n`/`\"` gets those decoded.
  String _unescape(String s) {
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      final c = s[i];
      if (c == r'\' && i + 1 < s.length) {
        final next = s[i + 1];
        switch (next) {
          case 'n':
            buf.write('\n');
          case 't':
            buf.write('\t');
          case 'r':
            buf.write('\r');
          case '"':
            buf.write('"');
          case r'\':
            buf.write(r'\');
          case '/':
            buf.write('/');
          default:
            buf.write(c);
            buf.write(next);
        }
        i++;
      } else {
        buf.write(c);
      }
    }
    return buf.toString();
  }
}
