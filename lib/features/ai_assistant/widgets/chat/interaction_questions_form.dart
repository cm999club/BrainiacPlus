import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../models/interaction.dart';
import '../../models/interaction_draft.dart';
import 'interaction_option_grid.dart';
import 'option_preview.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Le domande di una richiesta dell'agente, da scegliere: solo disegno e
/// scelta. Niente invio, niente Esc, niente fuoco preso all'avvio: decide
/// chi lo ospita (la card della chat manda al broker, la Scheda
/// dell'ufficio riprende il compito).
///
/// Più domande si fanno una per volta: in alto a destra i passi (uno per
/// domanda, con la spunta se ha risposta) e ‹ › per spostarsi; una scelta
/// singola passa da sola alla domanda dopo.
///
/// Tastiera, col fuoco nel modulo (non in «Altro…»): con [digitKeys] le
/// cifre 1-9 scelgono un'opzione della domanda sullo schermo e si fermano
/// qui (non salgono mai a chi sta sopra, come la stanza 3D); ← → si spostano
/// tra le domande. Un clic nel modulo gli dà il fuoco.
class InteractionQuestionsForm extends StatefulWidget {
  final InteractionRequest request;
  final InteractionDraft draft;
  final ValueChanged<InteractionDraft> onChanged;

  /// Falso: in sola lettura (le opzioni non si scelgono, il campo non si
  /// scrive), ma ci si sposta ancora tra le domande per leggerle.
  final bool enabled;
  final bool digitKeys;

  /// La domanda sullo schermo, quando sono più d'una, se la tiene chi
  /// ospita il modulo (la card mostra «Avanti» sotto); null: la tiene il
  /// modulo.
  final int? step;
  final ValueChanged<int>? onStep;

  /// Il nodo del fuoco del modulo, se chi lo ospita lo vuole dare lui
  /// (la card lo prende quando appare).
  final FocusNode? focusNode;

  /// Invio in «Altro…».
  final VoidCallback? onTextSubmitted;

  /// Per un telefono: pulsanti grandi quanto un dito e parole più grandi; e
  /// dove c'è un'anteprima una scelta non passa da sola alla domanda dopo,
  /// perché senza puntatore l'anteprima si vede solo scegliendo.
  final bool touch;

  const InteractionQuestionsForm({
    super.key,
    required this.request,
    required this.draft,
    required this.onChanged,
    this.enabled = true,
    this.digitKeys = true,
    this.step,
    this.onStep,
    this.focusNode,
    this.onTextSubmitted,
    this.touch = false,
  });

  @override
  State<InteractionQuestionsForm> createState() =>
      _InteractionQuestionsFormState();
}

class _InteractionQuestionsFormState extends State<InteractionQuestionsForm> {
  FocusNode? _ownFocus;
  FocusNode get _focus =>
      widget.focusNode ??
      (_ownFocus ??= FocusNode(debugLabel: 'interaction-questions'));

  var _texts = <TextEditingController>[];
  var _textFocus = <FocusNode>[];

  /// La domanda sullo schermo e la bozza, aggiornate subito a ogni gesto:
  /// due tasti prima del fotogramma dopo non lavorano su dati vecchi. Chi
  /// ospita il modulo le riallinea a ogni ricostruzione.
  late var _ownStep = widget.step ?? 0;
  late var _draft = widget.draft;

  /// L'opzione sotto il puntatore, per domanda: l'anteprima la segue.
  final _hover = <String, int>{};

  InteractionRequest get _request => widget.request;
  List<InteractionQuestion> get _questions => _request.questions;
  int get _count => _questions.length;
  bool get _stepped => _count > 1;
  int get _step => _ownStep.clamp(0, _count == 0 ? 0 : _count - 1);
  bool get _onLast => _step >= _count - 1;

  @override
  void initState() {
    super.initState();
    _makeFields();
  }

  void _makeFields() {
    _texts = [
      for (final q in _questions)
        TextEditingController(text: widget.draft.texts[q.question] ?? ''),
    ];
    for (var i = 0; i < _texts.length; i++) {
      _texts[i].addListener(() => _typed(i));
    }
    _textFocus = [
      for (var i = 0; i < _questions.length; i++)
        FocusNode(debugLabel: 'interaction-questions.text.$i'),
    ];
  }

  void _dropFields() {
    for (final c in _texts) {
      c.dispose();
    }
    for (final f in _textFocus) {
      f.dispose();
    }
  }

  @override
  void didUpdateWidget(InteractionQuestionsForm old) {
    super.didUpdateWidget(old);
    _draft = widget.draft;
    if (widget.step case final step?) _ownStep = step;
    if (old.request.id != widget.request.id ||
        old.request.questions.length != widget.request.questions.length) {
      _dropFields();
      _makeFields();
      _ownStep = widget.step ?? 0;
      return;
    }
    // La bozza cambiata da fuori (la voce, un'altra vista della stessa
    // domanda): il campo la segue, il cursore in fondo.
    for (var i = 0; i < _questions.length; i++) {
      final want = _draft.texts[_questions[i].question] ?? '';
      if (_texts[i].text != want) {
        _texts[i].value = TextEditingValue(
          text: want,
          selection: TextSelection.collapsed(offset: want.length),
        );
      }
    }
  }

  @override
  void dispose() {
    _dropFields();
    _ownFocus?.dispose();
    super.dispose();
  }

  void _typed(int i) {
    final q = _questions[i];
    final text = _texts[i].text;
    if (text == (_draft.texts[q.question] ?? '')) return;
    _emit(_draft.text(q, text));
  }

  void _emit(InteractionDraft next) {
    _draft = next;
    widget.onChanged(next);
  }

  void _goTo(int step) {
    if (step < 0 || step >= _count) return;
    setState(() => _ownStep = step);
    widget.onStep?.call(step);
  }

  void _pick(InteractionQuestion q, String label) {
    if (!widget.enabled) return;
    _emit(_draft.pick(q, label));
    // Una scelta singola chiude la domanda: si passa alla prossima. L'ultima
    // resta, la si manda da chi ospita il modulo.
    final look = widget.touch && q.options.any((o) => o.preview != null);
    if (!q.multiSelect && _stepped && !_onLast && !look) _goTo(_step + 1);
  }

  static const _digits = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
    LogicalKeyboardKey.digit7,
    LogicalKeyboardKey.digit8,
    LogicalKeyboardKey.digit9,
  ];

  static const _numpad = [
    LogicalKeyboardKey.numpad1,
    LogicalKeyboardKey.numpad2,
    LogicalKeyboardKey.numpad3,
    LogicalKeyboardKey.numpad4,
    LogicalKeyboardKey.numpad5,
    LogicalKeyboardKey.numpad6,
    LogicalKeyboardKey.numpad7,
    LogicalKeyboardKey.numpad8,
    LogicalKeyboardKey.numpad9,
  ];

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    // Un numero scritto in «Altro…» è testo.
    final typing = _textFocus.contains(FocusManager.instance.primaryFocus);
    if (typing || _count == 0) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (_stepped) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        if (event is KeyDownEvent) _goTo(_step - 1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        if (event is KeyDownEvent) _goTo(_step + 1);
        return KeyEventResult.handled;
      }
    }
    if (!widget.digitKeys || keys.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    var index = _digits.indexOf(key);
    if (index < 0) index = _numpad.indexOf(key);
    if (index < 0) return KeyEventResult.ignored;
    // Scelte o no, le cifre si fermano qui: nella stanza muoverebbero la
    // vista.
    if (event is KeyDownEvent && widget.enabled) {
      final q = _questions[_step];
      if (index < q.options.length) _pick(q, q.options[index].label);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (_count == 0) return const SizedBox.shrink();
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: Listener(
        // Un clic nel modulo gli dà il fuoco: le cifre scelgono da lì.
        onPointerDown: (_) {
          if (widget.enabled && !_focus.hasFocus) _focus.requestFocus();
        },
        child: _stepped ? _steppedBody() : _questionBlock(0, _questions.first),
      ),
    );
  }

  Widget _steppedBody() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: _headerChip(_questions[_step].header),
            ),
          ),
          const SizedBox(width: 8),
          _stepper(),
        ],
      ),
      const SizedBox(height: 6),
      _questionBlock(_step, _questions[_step], withHeader: false),
    ],
  );

  /// In alto a destra: un passo per domanda (la spunta se ha risposta), ‹ ›
  /// e «2/4».
  Widget _stepper() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var i = 0; i < _count; i++)
        Padding(padding: const EdgeInsets.only(left: 4), child: _stepChip(i)),
      const SizedBox(width: 6),
      IconButton(
        key: const ValueKey('ask.prev'),
        tooltip: context.l10n.questionPrev,
        visualDensity: widget.touch ? null : VisualDensity.compact,
        iconSize: widget.touch ? 22 : 18,
        onPressed: _step > 0 ? () => _goTo(_step - 1) : null,
        icon: const Icon(Icons.chevron_left, color: Colors.white70),
      ),
      Text(
        '${_step + 1}/$_count',
        style: TextStyle(color: Colors.white.withValues(alpha: 0.75)),
      ),
      IconButton(
        key: const ValueKey('ask.next'),
        tooltip: context.l10n.questionNext,
        visualDensity: widget.touch ? null : VisualDensity.compact,
        iconSize: widget.touch ? 22 : 18,
        onPressed: _onLast ? null : () => _goTo(_step + 1),
        icon: const Icon(Icons.chevron_right, color: Colors.white70),
      ),
    ],
  );

  Widget _stepChip(int i) {
    final q = _questions[i];
    final answered = _draft.answered(q);
    final current = i == _step;
    final text = (_draft.texts[q.question] ?? '').trim();
    final picked = [
      ...?_draft.choices[q.question],
      if (q.allowText && text.isNotEmpty) text,
    ];
    final said = answered ? picked.join(', ') : context.l10n.questionUnanswered;
    return Semantics(
      button: true,
      selected: current,
      label: context.l10n.questionSemantics(
        '${i + 1}',
        '$_count',
        q.header,
        said,
      ),
      excludeSemantics: true,
      child: Tooltip(
        message: '${q.header}: $said',
        child: InkWell(
          key: ValueKey('ask.step.$i'),
          borderRadius: BorderRadius.circular(6),
          onTap: () => _goTo(i),
          child: Container(
            width: widget.touch ? 34 : 26,
            height: widget.touch ? 40 : 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: current
                  ? HudTheme.violet.withValues(alpha: 0.55)
                  : answered
                  ? HudTheme.violet.withValues(alpha: 0.2)
                  : null,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: current
                    ? HudTheme.violetSoft
                    : Colors.white.withValues(alpha: 0.3),
              ),
            ),
            child: answered && !current
                ? const Icon(Icons.check, size: 14, color: Colors.white)
                : Text(
                    '${i + 1}',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _headerChip(String header) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: HudTheme.violet.withValues(alpha: 0.35),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      header,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(color: Colors.white, fontSize: 12),
    ),
  );

  Widget _questionBlock(
    int index,
    InteractionQuestion q, {
    bool withHeader = true,
  }) {
    final picked = _draft.choices[q.question] ?? const [];
    return Column(
      key: ValueKey('ask.question.$index'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (withHeader && q.header.isNotEmpty) ...[
          _headerChip(q.header),
          const SizedBox(height: 6),
        ],
        Text(
          q.question,
          style: TextStyle(
            color: Colors.white,
            fontSize: widget.touch ? 17 : 15,
            height: widget.touch ? 1.35 : null,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (widget.touch && q.multiSelect)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              context.l10n.pqMulti,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.7),
                fontSize: 13,
              ),
            ),
          ),
        const SizedBox(height: 8),
        if (q.groups.isNotEmpty)
          InteractionOptionGrid(
            question: q,
            picked: picked,
            enabled: widget.enabled,
            onPick: (label) => _pick(q, label),
          )
        else if (q.options.any((o) => o.preview != null))
          _withPreview(q, _optionList(q, picked), picked)
        else
          _optionList(q, picked),
        if (q.allowText)
          TextField(
            key: ValueKey('ask.text.$index'),
            controller: _texts[index],
            focusNode: _textFocus[index],
            enabled: widget.enabled,
            style: TextStyle(
              color: Colors.white,
              fontSize: widget.touch ? 16 : null,
            ),
            // Quanto ne accetta il computer da un telefono.
            maxLength: widget.touch ? 1000 : null,
            minLines: 1,
            maxLines: widget.touch ? 4 : 1,
            onSubmitted: (_) => widget.onTextSubmitted?.call(),
            decoration: InputDecoration(
              isDense: !widget.touch,
              counterText: '',
              hintText: context.l10n.questionOther,
              hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
            ),
          ),
      ],
    );
  }

  Widget _optionList(InteractionQuestion q, List<String> picked) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (var o = 0; o < q.options.length; o++)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: MouseRegion(
            onEnter: (_) => setState(() => _hover[q.question] = o),
            onExit: (_) {
              if (_hover[q.question] == o) {
                setState(() => _hover.remove(q.question));
              }
            },
            child: _optionButton(q, o, picked.contains(q.options[o].label)),
          ),
        ),
    ],
  );

  /// Quale anteprima si vede: quella sotto il puntatore, poi la scelta,
  /// poi la consigliata, poi la prima.
  int _previewIndex(InteractionQuestion q, List<String> picked) {
    final hover = _hover[q.question];
    if (hover != null && hover < q.options.length) return hover;
    final chosen = q.options.indexWhere((o) => picked.contains(o.label));
    if (chosen >= 0) return chosen;
    final advised = q.options.indexWhere((o) => o.recommended);
    return advised >= 0 ? advised : 0;
  }

  /// Opzioni e anteprima: affiancate se c'è posto, altrimenti una sotto
  /// l'altra.
  Widget _withPreview(
    InteractionQuestion q,
    Widget options,
    List<String> picked,
  ) {
    final index = _previewIndex(q, picked);
    final pane = OptionPreviewPane(
      key: ValueKey('ask.preview.${q.question}'),
      option: q.options[index],
      number: index + 1,
    );
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 620
          ? Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 5, child: options),
                  const SizedBox(width: 14),
                  Expanded(flex: 7, child: pane),
                ],
              ),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                options,
                Padding(padding: const EdgeInsets.only(bottom: 8), child: pane),
              ],
            ),
    );
  }

  Widget _optionButton(InteractionQuestion q, int index, bool selected) {
    final option = q.options[index];
    return Semantics(
      selected: selected,
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton(
          key: ValueKey('ask.option.${q.question}.$index'),
          onPressed: widget.enabled ? () => _pick(q, option.label) : null,
          style: OutlinedButton.styleFrom(
            alignment: Alignment.centerLeft,
            padding: widget.touch
                ? const EdgeInsets.symmetric(horizontal: 14, vertical: 13)
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            backgroundColor: selected
                ? HudTheme.violet.withValues(alpha: 0.35)
                : null,
            side: BorderSide(
              color: selected
                  ? HudTheme.violetSoft
                  : Colors.white.withValues(alpha: 0.25),
            ),
          ),
          child: Row(
            children: [
              if (q.multiSelect)
                Icon(
                  selected ? Icons.check_box : Icons.check_box_outline_blank,
                  size: 18,
                  color: Colors.white70,
                )
              else
                Text(
                  '${index + 1}',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
                ),
              const SizedBox(width: 10),
              // Su un telefono la miniatura ruberebbe metà delle parole:
              // l'anteprima intera sta subito sotto.
              if (option.preview case final preview? when !widget.touch) ...[
                PreviewThumb(preview: preview, selected: selected),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          option.label,
                          style: TextStyle(
                            fontSize: widget.touch ? 15.5 : null,
                            color: Colors.white.withValues(
                              alpha: widget.enabled ? 1 : 0.7,
                            ),
                          ),
                        ),
                        if (option.recommended) const RecommendedBadge(),
                      ],
                    ),
                    if (option.description != null)
                      Text(
                        option.description!,
                        style: TextStyle(
                          color: Colors.white.withValues(
                            alpha: widget.touch ? 0.75 : 0.65,
                          ),
                          fontSize: widget.touch ? 13.5 : 12,
                        ),
                      ),
                  ],
                ),
              ),
              // Scelta: anche col segno, non solo col colore.
              if (selected && !q.multiSelect)
                const Icon(Icons.done, size: 16, color: Colors.white),
            ],
          ),
        ),
      ),
    );
  }
}

/// Il segno «Consigliata» accanto a un'opzione: stella e parola, non solo
/// colore.
class RecommendedBadge extends StatelessWidget {
  const RecommendedBadge({super.key});

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('ask.recommended'),
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: HudTheme.ok.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: HudTheme.ok.withValues(alpha: 0.55)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.star_rounded, size: 13, color: HudTheme.ok),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            context.l10n.interactionRecommended,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: HudTheme.ok,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );
}
