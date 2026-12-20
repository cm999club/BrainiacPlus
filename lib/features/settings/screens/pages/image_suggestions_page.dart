import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/image_engine/image_functions.dart';
import '../../../../core/image_engine/image_suggestions.dart';
import '../../../../core/layout/breakpoints.dart';
import '../../../../core/model_catalog/fit.dart';
import '../../../../core/theme/app_icons.dart';
import '../../providers/image_engine_providers.dart';
import '../../providers/image_suggestions_provider.dart';
import '../../widgets/ai/image_engine/suggestion_row.dart';
import '../../widgets/ai/model_params/param_controls.dart';
import '../../widgets/settings_action.dart';
import '../../widgets/settings_card.dart';
import '../../widgets/settings_grid.dart';
import '../../widgets/settings_spacing.dart';
import '../../widgets/settings_text.dart';
import 'settings_subpage.dart';

/// How many rows only to look at show before «Mostra tutti».
const _lookFirst = 8;

/// «Modelli consigliati» (spec 2026-11-23-image-engine-deck, §12): for
/// every function, the pipelines and their GGUF versions as the snapshot
/// ranks them ([imageSuggestionsProvider]: how they fit now, then how
/// known), the unsuitable under «Non adatti» with their reason; the
/// repositories only to look at; and, on top, what each source said and
/// when, with «Aggiorna».
///
/// The snapshot is rated again with every reading of the GPU (about every
/// 3 s, asking nothing): the page keeps the previous one on the screen
/// meanwhile.
class ImageSuggestionsPage extends ConsumerWidget {
  const ImageSuggestionsPage({super.key});

  static const title = 'Modelli consigliati';

  /// Pushes the page over the settings: Esc and «Indietro» go back there.
  static Future<void> open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const ImageSuggestionsPage()));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final read = ref.watch(imageSuggestionsProvider);
    final snapshot = read.valueOrNull;
    final now = ref.watch(suggestionsClockProvider)();
    final templates = ref.watch(comfyTemplatesProvider).valueOrNull;
    final line = snapshot == null
        ? read.hasError && !read.isLoading
              ? context.l10n.isCantRead
              : context.l10n.isAsking
        : sourcesStatusLine(
            snapshot.sources,
            now,
            comfyVersion: templates?.version,
            l10n: context.l10n,
          );
    final byFunction = <ImageFunction, List<(ImageSuggestion, FitVerdict)>>{};
    for (final r
        in snapshot?.ranked ?? const <(ImageSuggestion, FitVerdict)>[]) {
      (byFunction[r.$1.function] ??= []).add(r);
    }
    final look = snapshot?.lookOnly ?? const <ImageSuggestion>[];
    // A workflow's example is asked only while ComfyUI answers.
    final live = templates != null && !templates.fromCache;

    Widget gap() => const SizedBox(height: SettingsSpacing.cardGap);
    return SettingsSubpage(
      title: context.l10n.isTitle,
      subtitle: context.l10n.isSubtitle,
      // The suggestions in a grid on a desktop (user, 2026-12-15).
      maxContentWidth: Breakpoints.maxContent,
      children: [
        SettingsCard(
          key: const ValueKey('image.suggestions.head'),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  line,
                  key: const ValueKey('image.suggestions.sources'),
                  style: SettingsText.helper,
                ),
              ),
              const SizedBox(width: 12),
              SettingsAction(
                key: const ValueKey('image.suggestions.refresh'),
                label: context.l10n.isRefresh,
                icon: AppIcons.refresh,
                onPressed: () =>
                    ref.read(imageSuggestionsRefresh.notifier).state++,
              ),
            ],
          ),
        ),
        gap(),
        if (snapshot != null && byFunction.isEmpty && look.isEmpty) ...[
          Text(context.l10n.isNothing, style: SettingsText.helper),
          gap(),
        ],
        if (byFunction.isNotEmpty) ...[
          _groups(context, byFunction, live: live),
          gap(),
        ],
        if (look.isNotEmpty) _lookOnly(context, look, live: live),
      ],
    );
  }

  /// The cards of the functions, side by side when their rows leave room
  /// ([SettingsSpanFlow]).
  Widget _groups(
    BuildContext context,
    Map<ImageFunction, List<(ImageSuggestion, FitVerdict)>> byFunction, {
    required bool live,
  }) {
    final shown = [
      for (final f in ImageFunction.values)
        if (byFunction[f] case final rows?) (f, rows),
    ];
    int widest(List<(ImageSuggestion, FitVerdict)> rows) {
      final suited = rows.where((r) => r.$2.suitable).length;
      return suited > rows.length - suited ? suited : rows.length - suited;
    }

    return SettingsSpanFlow(
      minColumnWidth: 340,
      maxColumns: 4,
      gap: SettingsSpacing.cardGap,
      spans: [for (final (_, rows) in shown) widest(rows)],
      cardOf: (i, columns) => _group(
        context,
        shown[i].$1,
        shown[i].$2,
        live: live,
        columns: columns,
      ),
    );
  }

  /// The rows of [f], as ranked: those that suit, then «Non adatti».
  Widget _group(
    BuildContext context,
    ImageFunction f,
    List<(ImageSuggestion, FitVerdict)> rows, {
    required bool live,
    required int columns,
  }) {
    Widget tile((ImageSuggestion, FitVerdict) r) => SuggestionRow(
      key: ValueKey('image.suggestions.${r.$1.id}'),
      suggestion: r.$1,
      fit: r.$2,
      cover: true,
      preview: live,
    );
    final suited = [
      for (final r in rows)
        if (r.$2.suitable) r,
    ];
    final unsuited = [
      for (final r in rows)
        if (!r.$2.suitable) r,
    ];
    return SettingsCard(
      key: ValueKey('image.suggestions.group.${f.name}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsCardHeader(title: f.label),
          if (suited.isNotEmpty) ...[
            const SizedBox(height: 12),
            SettingsGrid(
              columns: columns,
              children: [for (final r in suited) tile(r)],
            ),
          ],
          if (unsuited.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(context.l10n.rrUnsuitable, style: SettingsText.fieldLabel),
            const SizedBox(height: 10),
            SettingsGrid(
              columns: columns,
              children: [for (final r in unsuited) tile(r)],
            ),
          ],
        ],
      ),
    );
  }

  /// «Da guardare»: the rest of Hugging Face's lists (spec §12.2).
  Widget _lookOnly(
    BuildContext context,
    List<ImageSuggestion> look, {
    required bool live,
  }) {
    Widget tile(ImageSuggestion s) => SuggestionRow(
      key: ValueKey('image.suggestions.${s.id}'),
      suggestion: s,
      cover: true,
      preview: live,
    );
    return SettingsCard(
      key: const ValueKey('image.suggestions.look'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsCardHeader(
            title: context.l10n.isLookTitle,
            subtitle: context.l10n.isLookSub,
          ),
          const SizedBox(height: 12),
          SettingsGrid(
            minTileWidth: 320,
            children: [for (final s in look.take(_lookFirst)) tile(s)],
          ),
          if (look.length > _lookFirst)
            ParamExpansion(
              id: 'image.suggestions.look.all',
              title: context.l10n.rrShowAll('${look.length}'),
              children: [
                SettingsGrid(
                  minTileWidth: 320,
                  children: [for (final s in look.skip(_lookFirst)) tile(s)],
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// The line under «Aggiorna» (spec §12.5): what each source said and when,
/// a source that failed with the data it left: «Hugging Face: aggiornato
/// alle 10:32 · Hugging Bay: non risponde (restano i dati di ieri) ·
/// ComfyUI: workflow 0.11.114». unsloth is asked through Hugging Face's
/// API: its words are Hugging Face's. [comfyVersion] is the version of
/// ComfyUI's templates, never of ComfyUI itself.
String sourcesStatusLine(
  List<SourceStatus> sources,
  DateTime now, {
  String? comfyVersion,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  SourceStatus? of(SuggestionSource source) =>
      sources.where((s) => s.source == source).firstOrNull;
  final hf = _together(
    of(SuggestionSource.huggingFace),
    of(SuggestionSource.unsloth),
  );
  final hb = of(SuggestionSource.huggingBay);
  final comfy = of(SuggestionSource.comfy);
  return [
    if (hf != null) 'Hugging Face: ${_said(hf, now, t)}',
    if (hb != null) 'Hugging Bay: ${_said(hb, now, t)}',
    if (comfy != null) 'ComfyUI: ${_comfySaid(comfy, now, comfyVersion, t)}',
  ].join(' · ');
}

/// The line of the sources in the small card «Consigliati» (spec §12.5,
/// shortened): when Hugging Face (with unsloth, asked through its API) and
/// Hugging Bay last answered. Together when both did, as old as the older:
/// «Hugging Face e Hugging Bay: alle 10:32»; each its own when one did not:
/// «Hugging Face: alle 10:32 · Hugging Bay: non risponde». Empty when
/// neither was asked.
String shortSourcesLine(
  List<SourceStatus> sources,
  DateTime now, [
  AppLocalizations? l10n,
]) {
  final t = l10n ?? italianL10n;
  SourceStatus? of(SuggestionSource source) =>
      sources.where((s) => s.source == source).firstOrNull;
  final hf = _together(
    of(SuggestionSource.huggingFace),
    of(SuggestionSource.unsloth),
  );
  final hb = of(SuggestionSource.huggingBay);
  // «alle 10:32», «ieri alle 9:05», «il 21 novembre».
  String when(DateTime at) => switch (_daysBefore(at, now)) {
    0 => t.isAt(_clock(at)),
    1 => t.isYesterdayAt(_clock(at)),
    _ => t.isOnDate(_dayMonth(at, t)),
  };
  String said(SourceStatus s) => s.failed
      ? t.isNoAnswer
      : s.readAt == null
      ? t.isNoData
      : when(s.readAt!);
  // When each answered; null when it did not, or said nothing.
  final hfAt = hf == null || hf.failed ? null : hf.readAt;
  final hbAt = hb == null || hb.failed ? null : hb.readAt;
  if (hfAt != null && hbAt != null) {
    final older = hfAt.isBefore(hbAt) ? hfAt : hbAt;
    return t.isBoth(when(older));
  }
  return [
    if (hf != null) 'Hugging Face: ${said(hf)}',
    if (hb != null) 'Hugging Bay: ${said(hb)}',
  ].join(' · ');
}

/// Two statuses of the same API as one: failed when one failed, as old as
/// the older.
SourceStatus? _together(SourceStatus? a, SourceStatus? b) {
  if (a == null || b == null) return a ?? b;
  final at = [a.readAt, b.readAt].whereType<DateTime>().fold<DateTime?>(
    null,
    (older, t) => older == null || t.isBefore(older) ? t : older,
  );
  return SourceStatus(
    source: a.source,
    readAt: at,
    failed: a.failed || b.failed,
    fromCache: a.fromCache || b.fromCache,
  );
}

/// «aggiornato alle 10:32», «non risponde (restano i dati di ieri)».
String _said(SourceStatus s, DateTime now, AppLocalizations t) {
  final at = s.readAt;
  if (s.failed) {
    return at == null ? t.isNoAnswer : t.isNoAnswerKeep(_ofDay(at, now, t));
  }
  if (at == null) return t.isNoData;
  return t.isUpdated(switch (_daysBefore(at, now)) {
    0 => t.isAt(_clock(at)),
    1 => t.isYesterdayAt(_clock(at)),
    _ => t.isOnDate(_dayMonth(at, t)),
  });
}

/// ComfyUI's templates: «workflow 0.11.114», their version while it
/// answers (named as theirs: ComfyUI's own is another, 0.46.0 on
/// 2026-11-24), else when it last gave them.
String _comfySaid(
  SourceStatus s,
  DateTime now,
  String? version,
  AppLocalizations t,
) {
  final at = s.readAt;
  if (s.failed || at == null) return t.isNoAnswer;
  if (s.fromCache) return t.isComfyOff(_ofDay(at, now, t));
  return version != null && version.isNotEmpty
      ? 'workflow $version'
      : t.isReadAt(_clock(at));
}

/// «delle 8:05», «di ieri», «del 21 novembre».
String _ofDay(DateTime at, DateTime now, AppLocalizations t) =>
    switch (_daysBefore(at, now)) {
      0 => t.isOfClock(_clock(at)),
      1 => t.isOfYesterday,
      _ => t.isOfDate(_dayMonth(at, t)),
    };

/// «21 novembre», «November 21».
String _dayMonth(DateTime at, AppLocalizations t) =>
    t.dayMonth('${at.day}', t.monthName('${at.month}'));

/// How many calendar days [at] is before [now].
int _daysBefore(DateTime at, DateTime now) {
  final day = DateTime(at.year, at.month, at.day);
  final today = DateTime(now.year, now.month, now.day);
  return (today.difference(day).inHours / 24).round();
}

/// «10:32», «8:05».
String _clock(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';
