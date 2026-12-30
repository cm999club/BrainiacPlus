import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../ai_assistant/models/work_kit.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/widgets/settings_text.dart';
import '../controllers/automation_kit_options.dart';
import '../services/automation_kit_words.dart';
import 'automation_ink.dart';
import 'automation_kit_picker.dart';
import 'project_field.dart' show folderName;

/// Il guasto di ogni cosa scelta che adesso non c'è, per nome: un server
/// scollegato, una skill cancellata, WhatsApp da collegare. Lo leggono il
/// modulo, il riepilogo e la riga della lista, così dicono la stessa cosa.
Map<String, String> watchKitProblems(
  WidgetRef ref,
  WorkKit? kit,
  AppLocalizations t,
) {
  if (kit == null || !kit.readable) return const {};
  final options =
      kit.servers.isEmpty && kit.skills.every((s) => s.server == null)
      ? const <KitServerOption>[]
      : ref.watch(kitServerOptionsProvider);
  return {
    if (kit.whatsapp != null && !ref.watch(kitWhatsappLinkedProvider))
      'WhatsApp': t.akServerDown,
    for (final s in kit.servers) s.name: ?kitServerProblem(s, options, t),
    for (final s in kit.skills)
      if (kitSkillFile(s) case final path?
          when ref.watch(kitSkillFileGoneProvider(path)))
        s.name: t.akSkillGone,
    for (final s in kit.skills)
      if (s.server case final slug?)
        s.name: ?kitPromptProblem(slug, options, t),
  };
}

/// «Strumenti e skill»: quello che è stato scelto, una riga per cosa, e i
/// tre pulsanti che aprono la scelta sulla sua scheda.
class AutomationKitField extends ConsumerWidget {
  const AutomationKitField({
    super.key,
    required this.kit,
    required this.onChanged,
    this.reduceMotion = false,
  });

  final WorkKit? kit;
  final ValueChanged<WorkKit?> onChanged;
  final bool reduceMotion;

  Future<void> _pick(BuildContext context, KitTab tab) async {
    final picked = await showAutomationKitPicker(
      context,
      kit: kit ?? const WorkKit(),
      tab: tab,
      reduceMotion: reduceMotion,
    );
    if (picked != null) _give(picked);
  }

  void _give(WorkKit next) => onChanged(next.isEmpty ? null : next);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final kit = this.kit;
    if (kit != null && !kit.readable) return _unreadable(context);
    final problems = watchKitProblems(ref, kit, t);
    void tap(KitTab tab) => unawaited(_pick(context, tab));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (kit?.whatsapp case final wa?)
          _KitRow(
            slot: 'whatsapp',
            icon: AppIcons.comments,
            title: 'WhatsApp',
            detail: [
              wa.chats.isEmpty ? t.akNoChatChosen : kitChatNames(wa, t),
              wa.write ? t.akWaWrites : t.akWaReads,
            ].join(' · '),
            problem: problems['WhatsApp'],
            onTap: () => tap(KitTab.whatsapp),
            onRemove: () => _give(kit!.copyWith(clearWhatsapp: true)),
          ),
        for (final s in kit?.servers ?? const <KitServer>[])
          _KitRow(
            slot: 'server.${s.name}',
            icon: AppIcons.plug,
            title: s.name,
            detail: '${kitToolsLine(s, t)} · ${kitModeWord(s.mode, t)}',
            problem: problems[s.name],
            onTap: () => tap(KitTab.servers),
            onRemove: () => _give(
              kit!.copyWith(
                servers: [
                  for (final o in kit.servers)
                    if (o.name != s.name) o,
                ],
              ),
            ),
          ),
        for (final s in kit?.skills ?? const <KitSkill>[])
          _KitRow(
            slot: 'skill.${s.key}',
            icon: AppIcons.bookOpen,
            title: s.name,
            detail: s.server == null
                ? t.akSkillOf(folderName(s.projectPath!))
                : t.akSkillFrom(s.server!),
            problem: problems[s.name],
            onTap: () => tap(KitTab.skills),
            onRemove: () => _give(
              kit!.copyWith(
                skills: [
                  for (final o in kit.skills)
                    if (o.key != s.key) o,
                ],
              ),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (tab, icon, label) in [
              (KitTab.servers, AppIcons.plug, t.akAddServer),
              (KitTab.whatsapp, AppIcons.comments, 'WhatsApp'),
              (KitTab.skills, AppIcons.bookOpen, t.akAddSkill),
            ])
              OutlinedButton.icon(
                key: ValueKey('auto.editor.kit.add.${tab.name}'),
                onPressed: () => tap(tab),
                style: AutomationInk.secondary(context),
                icon: Icon(icon),
                label: Text(label),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          kit != null && kit.limitsServers ? t.akOnlyTheseNote : t.akNoneNote,
          key: const ValueKey('auto.editor.kit.note'),
          style: SettingsText.helper,
        ),
      ],
    );
  }

  Widget _unreadable(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(
              AppIcons.triangleAlert,
              size: 14,
              color: HudTheme.amber,
              applyTextScaling: true,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              context.l10n.akUnreadable,
              key: const ValueKey('auto.editor.kit.unreadable'),
              style: SettingsText.helper.copyWith(color: AutomationInk.body),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      OutlinedButton(
        key: const ValueKey('auto.editor.kit.restart'),
        onPressed: () => onChanged(null),
        style: AutomationInk.secondary(context),
        child: Text(context.l10n.akStartAgain),
      ),
    ],
  );
}

/// Una cosa scelta: il glifo, il nome, come la usa. Toccarla riapre la
/// scelta; il cestino la toglie.
class _KitRow extends StatelessWidget {
  const _KitRow({
    required this.slot,
    required this.icon,
    required this.title,
    required this.detail,
    required this.problem,
    required this.onTap,
    required this.onRemove,
  });

  final String slot;
  final IconData icon;
  final String title;
  final String detail;
  final String? problem;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final why = problem;
    final t = context.l10n;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.white.withValues(alpha: 0.04),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: AutomationInk.edge),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                container: true,
                button: true,
                label: [t.akEditItem(title), detail, ?why].join(', '),
                child: InkWell(
                  key: ValueKey('auto.editor.kit.$slot'),
                  onTap: onTap,
                  child: ExcludeSemantics(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                      child: Row(
                        children: [
                          Icon(
                            why == null ? icon : AppIcons.triangleAlert,
                            size: 18,
                            color: why == null
                                ? AutomationInk.body
                                : HudTheme.amber,
                            applyTextScaling: true,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    color: AutomationInk.title,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  why ?? detail,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: SettingsText.helper,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              key: ValueKey('auto.editor.kit.$slot.remove'),
              onPressed: onRemove,
              tooltip: t.akRemove(title),
              style: AutomationInk.focusRing(
                IconButton.styleFrom(
                  minimumSize: const Size(40, 40),
                  visualDensity: VisualDensity.standard,
                ),
              ),
              icon: Icon(
                AppIcons.delete,
                size: 16,
                color: AutomationInk.body,
                applyTextScaling: true,
              ),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}
