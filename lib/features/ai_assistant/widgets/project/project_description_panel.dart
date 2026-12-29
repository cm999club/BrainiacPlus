import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../models/description_doc.dart';
import '../../research/context_field.dart';
import '../../research/context_field_store.dart';
import '../../research/context_proposal.dart';
import '../../research/proposal_reload_token.dart';
import '../../services/project_description_service.dart';
import '../../services/project_file_io.dart' show readProjectFileText;
import 'panel_chrome.dart';
import 'proposal_banner.dart';
import 'proposal_review_dialog.dart' show confirmReplaceDraft;
import 'research_button.dart';
import 'unsaved_edits.dart';

/// The two ways to write a description: asked part by part, or as plain text.
enum DescriptionView { guided, text }

/// Editor for a project's description — what the project IS, in a few lines,
/// injected as the first block of every chat and agent run. Loads
/// `.brainiac/description.md`, or the manifest's description
/// (`pubspec.yaml` / `package.json`) until the user saves one of their own.
/// Frame-less: lives inside a docked or floating panel that supplies the
/// title bar.
class ProjectDescriptionPanel extends ConsumerStatefulWidget {
  final String projectPath;
  final ProjectDescriptionService service;

  /// Called after a save that reached the disk, so whoever shows the
  /// description elsewhere (the screen's subtitle) can refresh.
  final VoidCallback? onSaved;

  /// Told whether the panel holds edits the file does not have (see
  /// [ReportsUnsavedEdits]): the screen asks before it closes the window.
  final ValueNotifier<bool>? dirty;

  final DescriptionView initialView;

  const ProjectDescriptionPanel({
    super.key,
    required this.projectPath,
    this.service = const ProjectDescriptionService(),
    this.onSaved,
    this.dirty,
    this.initialView = DescriptionView.guided,
  });

  @override
  ConsumerState<ProjectDescriptionPanel> createState() =>
      _ProjectDescriptionPanelState();
}

class _ProjectDescriptionPanelState
    extends ConsumerState<ProjectDescriptionPanel>
    with ReportsUnsavedEdits<ProjectDescriptionPanel> {
  @override
  ValueNotifier<bool>? get unsavedEditsNotifier => widget.dirty;

  /// The whole text, as the file has it: the guided view writes here too, so
  /// there is one draft whichever view typed it.
  late final TextEditingController _controller;

  late DescriptionView _view = widget.initialView;

  /// The guided view's fields, one per part, and one for each heading the
  /// view does not know. Rebuilt when the text changes from elsewhere.
  final _parts = {
    for (final p in DescriptionPart.values) p: TextEditingController(),
  };
  var _others = <TextEditingController>[];
  late DescriptionDoc _doc;

  /// The text the fields were last filled from, or last wrote.
  String? _fieldsText;

  /// The README's first words, when the description is still empty.
  late final String? _readme = _readReadme();

  /// Every language's name for every part, so a file reads as parts in any.
  static final Map<DescriptionPart, Set<String>> _headings = () {
    final all = [
      for (final l in AppLocalizations.supportedLocales)
        lookupAppLocalizations(l),
    ];
    return {
      for (final p in DescriptionPart.values)
        if (p != DescriptionPart.what) p: {for (final t in all) _name(t, p)},
    };
  }();
  late bool _fromManifest;
  bool _justSaved = false;

  /// What the description said the last time the editor loaded or saved it:
  /// a proposal accepted from the banner changes the file under the editor.
  /// A failed save leaves it alone, so the edit stays unsaved.
  late String _onDisk;

  /// Whether the editor holds something the file does not: the text differs
  /// from [_onDisk], or it came from a proposal's «Modifica» (which saving
  /// settles). Focus and caret moves are not edits. «Salva», Ctrl+S and the
  /// guard that asks before the panel or the page closes all read this.
  @override
  bool get hasUnsavedEdits => _controller.text != _onDisk || _pending != null;

  /// What the last build showed, so the controller's notifications only
  /// rebuild the panel when «unsaved» actually changed.
  bool _shownUnsaved = false;

  /// The proposal whose text «Modifica» put in the editor. It goes away once
  /// the edited text is saved.
  ContextProposal? _pending;

  /// Bumps when this panel itself removes a proposal from disk (saving the
  /// edited text settles it): part of the banner's reload token, since the
  /// banner no longer reads the folder on every rebuild.
  int _proposalsSettled = 0;

  /// An accepted proposal rewrote the file while the editor held unsaved
  /// text: the editor kept it, and says the file moved on — while it holds
  /// text the file does not have.
  bool _draftKept = false;

  /// True when the last save failed: disk full, read-only project, folder
  /// gone.
  bool _saveFailed = false;

  @override
  void initState() {
    super.initState();
    final description = widget.service.resolve(widget.projectPath);
    _controller = TextEditingController(text: description.text);
    _fromManifest = description.fromManifest;
    _onDisk = description.text;
    _fillFields();
    _controller.addListener(() {
      if (_controller.text != _fieldsText) setState(_fillFields);
      final unsaved = hasUnsavedEdits;
      // The screen hears of the keystroke now, whether or not the panel
      // has to rebuild for it.
      reportUnsavedEdits(unsaved);
      if (unsaved == _shownUnsaved) return;
      setState(() {
        if (unsaved) _justSaved = false;
      });
    });
  }

  String? _readReadme() {
    for (final name in const ['README.md', 'readme.md', 'README']) {
      final text = readProjectFileText('${widget.projectPath}/$name');
      if (text != null) return readmeSummary(text);
    }
    return null;
  }

  /// The fields take what the text says.
  void _fillFields() {
    _doc = DescriptionDoc.parse(_controller.text, _headings);
    _fieldsText = _controller.text;
    for (final MapEntry(:key, :value) in _parts.entries) {
      final body = _doc.bodyOf(key);
      if (value.text != body) value.text = body;
    }
    final others = _doc.others;
    if (others.length != _others.length) {
      final old = _others;
      _others = [for (final _ in others) TextEditingController()];
      // Still in the tree until the next build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final c in old) {
          c.dispose();
        }
      });
    }
    for (final (i, b) in others.indexed) {
      if (_others[i].text != b.body) _others[i].text = b.body;
    }
  }

  /// A field changed: the text follows, and the other fields are not touched.
  void _write(DescriptionDoc doc) => setState(() {
    _doc = doc;
    _fieldsText = doc.text;
    _controller.text = doc.text;
  });

  void _revert() {
    setState(() {
      _pending = null;
      _saveFailed = false;
    });
    _controller.text = _onDisk;
  }

  @override
  void dispose() {
    _controller.dispose();
    for (final c in [..._parts.values, ..._others]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final ok = widget.service.save(widget.projectPath, _controller.text);
    if (ok) {
      _onDisk = _controller.text;
      final pending = _pending;
      if (pending != null) {
        const ProjectProposalsService().delete(widget.projectPath, pending.id);
        _proposalsSettled++;
      }
    }
    setState(() {
      // Once saved, the canonical file is ours: the manifest badge goes.
      if (ok) _fromManifest = false;
      // Unsaved edits stay «to save» when the write failed: [_onDisk] did not
      // move.
      _justSaved = ok;
      _saveFailed = !ok;
      if (ok) {
        _pending = null;
        _draftKept = false;
      }
    });
    if (ok) widget.onSaved?.call();
  }

  /// A proposal was accepted or discarded from the banner. A discard leaves
  /// the file as it was, and the editor with it. An accept wrote the file
  /// (and whoever shows the description elsewhere is told): the editor shows
  /// it, unless the user had typed something the file does not have — that
  /// draft is theirs, it stays (and stays unsaved).
  void _proposalChanged() {
    final description = widget.service.resolve(widget.projectPath);
    if (description.text == _onDisk &&
        description.fromManifest == _fromManifest) {
      setState(() {});
      return;
    }
    final keepDraft =
        _controller.text != _onDisk && _controller.text != description.text;
    _onDisk = description.text;
    if (keepDraft) {
      setState(() {
        _fromManifest = description.fromManifest;
        _justSaved = false;
        _draftKept = true;
      });
      widget.onSaved?.call();
      return;
    }
    _controller.text = description.text;
    setState(() {
      _fromManifest = description.fromManifest;
      _justSaved = false;
      _saveFailed = false;
      _pending = null;
      _draftKept = false;
    });
    widget.onSaved?.call();
  }

  /// «Modifica» in the review: the proposal's text — cut at the length the
  /// description allows — goes in the editor, to be changed and saved like
  /// any other edit. Unsaved text is not thrown away without asking.
  Future<void> _editProposal(ContextProposal p) async {
    if (_controller.text != _onDisk && !await confirmReplaceDraft(context)) {
      return;
    }
    if (!mounted) return;
    _controller.text = const ContextFieldStore().textToWrite(
      ContextField.description,
      p.content,
    );
    setState(() {
      _pending = p;
      _justSaved = false;
      _draftKept = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    // A research that ends, a chat run that ends and a background task of
    // this project that ends can all leave a proposal: their shared token
    // is the banner's reload token, so it reads the proposals again then
    // and not on every rebuild of the panel. It must not be re-keyed
    // instead: a review open behind the research would lose its banner,
    // and with it the news that the file changed.
    final proposalsToken = ref.watch(
      proposalReloadTokenProvider(widget.projectPath),
    );
    _shownUnsaved = hasUnsavedEdits;
    reportUnsavedEdits(_shownUnsaved);
    // Typed to what the file says, the kept draft is gone, and so is the
    // notice: a new edit is one against the file as it is.
    if (!_shownUnsaved) _draftKept = false;
    final length = _controller.text.length;
    final over = length > ProjectDescriptionService.maxChars;
    return GlassPane(
      child: ProjectPanelSaveShortcut(
        enabled: _shownUnsaved,
        onSave: _save,
        child: ProjectPanelBody(
          top: [
            ProjectPanelHeader(
              icon: AppIcons.fileText,
              title: context.l10n.descTitle,
              hint: context.l10n.descSubtitle,
              trailing: ResearchHeaderTrailing(
                projectPath: widget.projectPath,
                field: ContextField.description,
                badge: _fromManifest
                    ? GlassPill(
                        context.l10n.descFromManifest,
                        color: GlassInk.warn,
                      )
                    : null,
              ),
            ),
            ResearchStatusLine(
              projectPath: widget.projectPath,
              field: ContextField.description,
            ),
            ProposalBanner(
              projectPath: widget.projectPath,
              field: ContextField.description,
              onChanged: _proposalChanged,
              reloadToken: (proposalsToken, _proposalsSettled),
              onEdit: _editProposal,
            ),
            if (_draftKept) const ProposalDraftNotice(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: GlassTabs<DescriptionView>(
                selected: _view,
                onSelect: (v) => setState(() => _view = v),
                tabs: [
                  GlassTab(
                    DescriptionView.guided,
                    context.l10n.descViewGuided,
                    AppIcons.listChecks,
                    key: const Key('desc-view-guided'),
                    count: '${_doc.filled}/${DescriptionPart.values.length}',
                  ),
                  GlassTab(
                    DescriptionView.text,
                    context.l10n.descViewText,
                    AppIcons.fileText,
                    key: const Key('desc-view-text'),
                  ),
                ],
              ),
            ),
          ],
          content: switch (_view) {
            DescriptionView.guided => _guided(context),
            DescriptionView.text => const [],
          },
          fill: _view == DescriptionView.guided
              ? null
              : TextField(
                  controller: _controller,
                  maxLines: null,
                  expands: true,
                  maxLength: ProjectDescriptionService.maxChars,
                  buildCounter: _noCounter,
                  textAlignVertical: TextAlignVertical.top,
                  style: const TextStyle(fontSize: 13.5, height: 1.5),
                  decoration: InputDecoration(hintText: context.l10n.descHint),
                ),
          footer: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: GlassMeter(
                  value: length / ProjectDescriptionService.maxChars,
                  tone: over ? GlassInk.warn : null,
                  label: over
                      ? context.l10n.descOver
                      : context.l10n.descBudget(
                          length,
                          ProjectDescriptionService.maxChars,
                        ),
                ),
              ),
              ProjectPanelSaveBar(
                dirty: _shownUnsaved,
                justSaved: _justSaved,
                failedFile: _saveFailed ? '.brainiac/description.md' : null,
                onSave: _save,
                onRevert: _revert,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The meter under the editor counts for both views.
  static Widget? _noCounter(
    BuildContext context, {
    required int currentLength,
    required bool isFocused,
    required int? maxLength,
  }) => null;

  List<Widget> _guided(BuildContext context) {
    final readme = _controller.text.trim().isEmpty ? _readme : null;
    return [
      for (final part in DescriptionPart.values)
        _part(
          context,
          part,
          action: part == DescriptionPart.what && readme != null
              ? OutlinedButton.icon(
                  key: const Key('desc-from-readme'),
                  onPressed: () {
                    final words = _cut(readme);
                    _parts[part]!.text = words;
                    _write(_doc.withPart(part, words, heading: ''));
                  },
                  icon: const Icon(AppIcons.bookOpen),
                  label: Text(context.l10n.descFromReadme),
                )
              : null,
        ),
      for (final (i, other) in _doc.others.indexed)
        GlassSection(
          title: other.title,
          icon: AppIcons.hash,
          child: _field(
            _others[i],
            onChanged: (text) => _write(_doc.withOther(i, text)),
          ),
        ),
    ];
  }

  /// A README's paragraph can be long: the sentences that fit.
  static String _cut(String text) {
    const most = 400;
    if (text.length <= most) return text;
    final end = text.lastIndexOf('. ', most);
    return end > 80 ? text.substring(0, end + 1) : text.substring(0, most);
  }

  static String _name(AppLocalizations t, DescriptionPart part) =>
      switch (part) {
        DescriptionPart.what => t.descWhat,
        DescriptionPart.audience => t.descAudience,
        DescriptionPart.does => t.descDoes,
        DescriptionPart.not => t.descNot,
        DescriptionPart.words => t.descWords,
      };

  Widget _part(BuildContext context, DescriptionPart part, {Widget? action}) {
    final t = context.l10n;
    final (icon, hint, example) = switch (part) {
      DescriptionPart.what => (
        AppIcons.speech,
        t.descWhatHint,
        t.descWhatExample,
      ),
      DescriptionPart.audience => (
        AppIcons.people,
        t.descAudienceHint,
        t.descAudienceExample,
      ),
      DescriptionPart.does => (
        AppIcons.listChecks,
        t.descDoesHint,
        t.descDoesExample,
      ),
      DescriptionPart.not => (
        AppIcons.shieldCheck,
        t.descNotHint,
        t.descNotExample,
      ),
      DescriptionPart.words => (
        AppIcons.languages,
        t.descWordsHint,
        t.descWordsExample,
      ),
    };
    final filled = _doc.bodyOf(part).trim().isNotEmpty;
    return GlassSection(
      title: _name(t, part),
      icon: icon,
      hint: hint,
      actions: [
        if (filled)
          const Icon(AppIcons.checkCircle, size: 18, color: GlassInk.done),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _field(
            _parts[part]!,
            key: Key('desc-part-${part.name}'),
            hint: example,
            onChanged: (text) =>
                _write(_doc.withPart(part, text, heading: _name(t, part))),
          ),
          if (action != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: action,
              ),
            ),
        ],
      ),
    );
  }

  Widget _field(
    TextEditingController controller, {
    Key? key,
    String? hint,
    required ValueChanged<String> onChanged,
  }) => TextField(
    key: key,
    controller: controller,
    minLines: 2,
    maxLines: 10,
    style: const TextStyle(fontSize: 13.5, height: 1.5),
    onChanged: onChanged,
    decoration: InputDecoration(hintText: hint, hintMaxLines: 3),
  );
}
