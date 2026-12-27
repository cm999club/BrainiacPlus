import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/webview/app_webview.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../widgets/chat/markdown_text.dart';
import 'artifact_card.dart';
import 'artifact_scope.dart';
import 'chat_artifact.dart';
import '../../../core/widgets/code_editor/code_editor.dart';
import 'doc_editor.dart';

final bool _onPhone = Platform.isAndroid || Platform.isIOS;

/// Un artefatto aperto: testata col titolo e le azioni, poi Anteprima o
/// Sorgente. Sta nel pannello accanto alla chat o in una pagina sua.
///
/// Una pagina HTML non si disegna qui: si apre con un clic nella finestra
/// web di BrainiacPlus (su Linux, spec 2026-12-04) o nel browser, e qui
/// resta il sorgente.
class ArtifactView extends StatefulWidget {
  final ChatArtifact artifact;
  final VoidCallback? onClose;

  const ArtifactView({super.key, required this.artifact, this.onClose});

  @override
  State<ArtifactView> createState() => _ArtifactViewState();
}

class _ArtifactViewState extends State<ArtifactView> {
  bool _source = false;
  bool _copied = false;
  bool _editing = false;
  String? _notice;
  final _text = CodeEditorController();
  ArtifactController? _scope;

  ChatArtifact get _a => widget.artifact;
  String get _key => ArtifactController.artifactKey(_a);

  /// Il contenuto come la persona l'ha lasciato: la sua bozza, se l'ha
  /// modificato, altrimenti quello del modello.
  String get _content => _local ?? _a.content;
  String? _local;
  bool get _edited => _local != null && _local != _a.content;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final first = _scope == null;
    _scope = ArtifactScope.maybeOf(context);
    if (first) {
      _local = _scope?.draft(_key);
      _text.load(_content);
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _changed(String text) {
    _local = text == _a.content ? null : text;
    _scope?.setDraft(_key, _local);
    setState(() {});
  }

  void _revert() {
    _scope?.setDraft(_key, null);
    setState(() {
      _local = null;
      _text.load(_a.content);
      _editing = false;
    });
  }

  bool get _hasPreview =>
      _a.type == ArtifactType.markdown || _a.type == ArtifactType.svg;

  @override
  void didUpdateWidget(ArtifactView old) {
    super.didUpdateWidget(old);
    if (old.artifact.id != widget.artifact.id) {
      _source = false;
      _notice = null;
      _editing = false;
      _local = _scope?.draft(_key);
      _text.load(_content);
    } else if (_local == null && old.artifact.content != _a.content) {
      // La risposta sta ancora arrivando: il campo segue il modello finché
      // la persona non ci ha scritto.
      _text.load(_a.content);
    }
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _content));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: _a.title,
        fileName: _a.fileName,
        // Sul telefono il file lo scrive il sistema, dove la persona ha
        // scelto: il percorso che torna non si apre in scrittura.
        bytes: _onPhone ? utf8.encode(_content) : null,
      );
      if (path == null) return;
      if (!_onPhone) await File(path).writeAsString(_content, flush: true);
      if (mounted) setState(() => _notice = l10n.artifactSaved(path));
    } catch (e) {
      if (mounted) setState(() => _notice = l10n.artifactSaveFailed('$e'));
    }
  }

  /// La pagina in una cartella temporanea nuova (nome non indovinabile),
  /// poi il browser predefinito. Solo su un clic della persona.
  Future<void> _openInBrowser() async {
    final l10n = context.l10n;
    try {
      final dir = await Directory.systemTemp.createTemp('brainiac_artefatto_');
      final file = File('${dir.path}/${_a.fileName}');
      await file.writeAsString(_content, flush: true);
      await launchUrl(Uri.file(file.path));
    } catch (e) {
      if (mounted) setState(() => _notice = l10n.artifactSaveFailed('$e'));
    }
  }

  /// La pagina nella finestra web di BrainiacPlus, dalla stessa cartella
  /// temporanea nuova. La finestra lascia aprire da sola solo pagine web: il
  /// file lo apre l'app ([AppWebviewWindows.showFile]).
  Future<void> _openInWindow() async {
    final l10n = context.l10n;
    try {
      final dir = await Directory.systemTemp.createTemp('brainiac_artefatto_');
      final file = File('${dir.path}/${_a.fileName}');
      await file.writeAsString(_content, flush: true);
      await AppWebviewWindows.shared.showFile(file);
    } catch (e) {
      if (mounted) setState(() => _notice = l10n.artifactSaveFailed('$e'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final showSource =
        !_hasPreview ||
        _source ||
        (_a.type == ArtifactType.svg && !_a.complete);
    _text.language = _languageOf();
    final lines = _content.isEmpty ? 0 : '\n'.allMatches(_content).length + 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Row(
            children: [
              Icon(artifactIcon(_a.type), size: 18, color: HudTheme.violetSoft),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            _a.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (_edited)
                          UnsavedDot(tooltip: l10n.artifactEditedTip),
                      ],
                    ),
                    Text(
                      _a.complete
                          ? '${artifactKindLabel(context, _a)} · '
                                '${l10n.artifactLines(lines)}'
                          : '${artifactKindLabel(context, _a)} · '
                                '${l10n.artifactWriting}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.55),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.onClose != null)
                IconButton(
                  key: const ValueKey('artifact.close'),
                  tooltip: l10n.artifactClose,
                  onPressed: widget.onClose,
                  icon: const Icon(AppIcons.close, size: 18),
                  color: Colors.white70,
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_a.complete)
                _action(
                  key: 'artifact.edit',
                  icon: _editing ? AppIcons.read : AppIcons.edit,
                  label: _editing ? l10n.chatFileRead : l10n.chatFileEdit,
                  onPressed: () => setState(() => _editing = !_editing),
                ),
              if (_edited)
                _action(
                  key: 'artifact.revert',
                  icon: AppIcons.undo,
                  label: l10n.artifactRevert,
                  onPressed: _revert,
                ),
              if (_hasPreview && !_editing)
                SegmentedButton<bool>(
                  key: const ValueKey('artifact.mode'),
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text(l10n.artifactPreview),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text(l10n.artifactSource),
                    ),
                  ],
                  selected: {_source},
                  onSelectionChanged: (s) => setState(() => _source = s.first),
                  style: SegmentedButton.styleFrom(
                    foregroundColor: Colors.white70,
                    selectedForegroundColor: Colors.white,
                    selectedBackgroundColor: HudTheme.violet.withValues(
                      alpha: 0.35,
                    ),
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.15),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              _action(
                key: 'artifact.copy',
                icon: _copied ? AppIcons.check : AppIcons.copy,
                label: _copied ? l10n.artifactCopied : l10n.artifactCopy,
                onPressed: _copy,
              ),
              _action(
                key: 'artifact.save',
                icon: AppIcons.save,
                label: l10n.artifactSave,
                onPressed: _a.complete ? _save : null,
              ),
              if ((_a.type == ArtifactType.html ||
                      _a.type == ArtifactType.svg) &&
                  appWebviewSupported)
                _action(
                  key: 'artifact.window',
                  icon: AppIcons.appWindow,
                  label: l10n.artifactOpenInWindow,
                  onPressed: _a.complete ? _openInWindow : null,
                ),
              // Android non lascia aprire a un'altra app un file privato di
              // questa: sul telefono si copia o si salva.
              if (!_onPhone &&
                  (_a.type == ArtifactType.html || _a.type == ArtifactType.svg))
                _action(
                  key: 'artifact.browser',
                  icon: AppIcons.externalLink,
                  label: l10n.artifactOpenInBrowser,
                  onPressed: _a.complete ? _openInBrowser : null,
                ),
            ],
          ),
        ),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              _notice!,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.7),
                fontSize: 12,
              ),
            ),
          ),
        Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
        Expanded(
          child: _editing || showSource
              ? _sourceView(editing: _editing)
              : SingleChildScrollView(
                  key: ValueKey('artifact.body.${_a.id}.$showSource'),
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
                  child: _preview(),
                ),
        ),
      ],
    );
  }

  Widget _action({
    required String key,
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
  }) => TextButton.icon(
    key: ValueKey(key),
    onPressed: onPressed,
    icon: Icon(icon, size: 15),
    label: Text(label),
    style: TextButton.styleFrom(
      foregroundColor: Colors.white70,
      textStyle: const TextStyle(fontSize: 12.5),
      visualDensity: VisualDensity.compact,
    ),
  );

  Widget _preview() {
    switch (_a.type) {
      case ArtifactType.markdown:
        return MarkdownText(_content, artifacts: false);
      case ArtifactType.svg:
        return Center(
          child: SvgPicture.string(
            _content,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stack) => Text(
              context.l10n.artifactBadSvg,
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        );
      case ArtifactType.html:
      case ArtifactType.code:
        return const SizedBox.shrink();
    }
  }

  String? _languageOf() => switch (_a.type) {
    ArtifactType.html || ArtifactType.svg => 'html',
    ArtifactType.markdown => 'md',
    ArtifactType.code => _a.language,
  };

  /// Il sorgente nell'editor condiviso: in sola lettura finché non si
  /// sceglie «Modifica», poi lo stesso editor scrive.
  Widget _sourceView({required bool editing}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_a.type == ArtifactType.html && !editing)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
            child: Text(
              context.l10n.artifactHtmlNote,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.65),
                fontSize: 12.5,
              ),
            ),
          ),
        Expanded(
          child: CodeEditor(
            key: ValueKey('artifact.source.${_a.id}'),
            controller: _text,
            readOnly: !editing,
            autofocus: editing,
            onChanged: _changed,
          ),
        ),
      ],
    );
  }
}
