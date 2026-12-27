import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../../core/widgets/logo_tile.dart';
import '../../models/plus_assistants.dart';
import '../../models/project_team.dart';
import 'add_squad_button.dart';

/// The colour of [s], the same in the strip, the task rows and their dots.
Color memberStatusColor(MemberStatus s) => switch (s) {
  MemberStatus.needsYou => AppColors.systemOrange,
  MemberStatus.failed => AppColors.systemRed,
  MemberStatus.working => AppColors.brandViolet,
  MemberStatus.waiting => AppColors.systemYellow,
  MemberStatus.queued => AppColors.systemTeal,
  MemberStatus.done => AppColors.systemGreen,
  MemberStatus.ready => AppColors.systemGray,
};

/// The icon of a specialist of `team_roles.dart`, by its id; the team's
/// icon for anyone else.
IconData roleIconOf(String? id) => switch (id) {
  'revisore' => AppIcons.teamReviewer,
  'tester' => AppIcons.teamTester,
  'sicurezza' => AppIcons.teamSecurity,
  'documentazione' => AppIcons.teamDocs,
  'interfaccia' => AppIcons.teamInterface,
  'architetto' => AppIcons.teamArchitect,
  'dart-e-flutter' => AppIcons.teamFlutter,
  'game-design' => AppIcons.teamGame,
  'sceneggiatura' => AppIcons.teamScript,
  'testi' => AppIcons.teamWriter,
  'grafica' => AppIcons.teamGraphics,
  'fotografia' => AppIcons.teamPhoto,
  'montaggio' => AppIcons.teamEditor,
  'audio' => AppIcons.teamAudio,
  'modellazione-3d' => AppIcons.team3d,
  'ricerca' => AppIcons.teamResearch,
  'controllo-finale' => AppIcons.teamFinalCheck,
  _ => AppIcons.agents,
};

/// A member's mark: the generalist's brain, a specialist's icon, a
/// language's logo, or the initial of a subagent the person wrote.
class TeamMemberMark extends StatelessWidget {
  final TeamMember member;
  final double size;
  const TeamMemberMark({super.key, required this.member, this.size = 26});

  @override
  Widget build(BuildContext context) {
    if (member.kind == MemberKind.language) {
      final plus = plusAssistantFor(member.agentId ?? '');
      if (plus != null) {
        return LogoTile(asset: plus.logo, label: plus.language, size: size);
      }
    }
    final icon = switch (member.kind) {
      MemberKind.generalist => AppIcons.teamGeneralist,
      MemberKind.specialist => roleIconOf(member.agentId),
      MemberKind.missing => AppIcons.warning,
      _ => null,
    };
    final generalist = member.kind == MemberKind.generalist;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: generalist
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.brandIndigo, AppColors.brandViolet],
              )
            : null,
        color: generalist ? null : Colors.white.withValues(alpha: 0.08),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: icon != null
          ? Icon(
              icon,
              size: size * 0.55,
              color: member.kind == MemberKind.missing
                  ? AppColors.systemOrange
                  : Colors.white,
            )
          : Text(
              member.name.isEmpty ? '?' : member.name.characters.first,
              style: TextStyle(
                fontSize: size * 0.45,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
    );
  }
}

/// The project's team above its tasks: one chip per member with what it
/// is doing now. A click shows only that member's tasks (again: all);
/// «Gestisci la squadra» opens the Sottoagenti panel, the only writer of
/// the subagent files.
class TeamStrip extends StatelessWidget {
  final List<TeamMember> team;

  /// The member whose tasks are shown alone, by record id.
  final String? selected;
  final ValueChanged<String?> onSelect;

  /// Null: no button (no project to manage).
  final VoidCallback? onManage;

  const TeamStrip({
    super.key,
    required this.team,
    required this.selected,
    required this.onSelect,
    this.onManage,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final onlyGeneralist = team.length == 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              t.baTeam.toUpperCase(),
              style: const TextStyle(
                fontSize: 10.5,
                letterSpacing: 1.2,
                fontWeight: FontWeight.w700,
                color: AppColors.textTertiary,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '${team.length}',
              style: const TextStyle(
                fontSize: 10.5,
                color: AppColors.textTertiary,
              ),
            ),
            const Spacer(),
            if (onManage != null)
              TextButton.icon(
                key: const ValueKey('bg-team-manage'),
                onPressed: onManage,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: AppColors.brandIndigo,
                  textStyle: DefaultTextStyle.of(
                    context,
                  ).style.copyWith(fontSize: 11.5, fontWeight: FontWeight.w600),
                ),
                icon: const Icon(AppIcons.teamAdd, size: 14),
                label: Text(t.baManageTeam),
              ),
          ],
        ),
        const SizedBox(height: 4),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (i, m) in team.indexed) ...[
                if (i > 0) const SizedBox(width: 6),
                _MemberChip(
                  key: ValueKey('bg-member-${m.recordId}'),
                  member: m,
                  selected: selected == m.recordId,
                  onTap: () =>
                      onSelect(selected == m.recordId ? null : m.recordId),
                ),
              ],
            ],
          ),
        ),
        if (onlyGeneralist && onManage != null) ...[
          const SizedBox(height: 6),
          Text(
            t.baTeamHint,
            key: const ValueKey('bg-team-hint'),
            style: const TextStyle(
              fontSize: 11,
              height: 1.35,
              color: AppColors.textTertiary,
            ),
          ),
          const SizedBox(height: 8),
          AddSquadButton(projectPath: team.single.ref.projectPath),
        ],
      ],
    );
  }
}

class _MemberChip extends StatelessWidget {
  final TeamMember member;
  final bool selected;
  final VoidCallback onTap;
  const _MemberChip({
    super.key,
    required this.member,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final color = memberStatusColor(member.status);
    final status = member.kind == MemberKind.missing
        ? t.baMemberMissing
        : t.baMemberStatus(member.status.name);
    final role = member.kind == MemberKind.generalist
        ? t.baGeneralistRole
        : member.role;
    final tip = [
      member.name,
      if (role.isNotEmpty) role,
      status,
      selected ? t.baAllMembers : t.baOnlyMember(member.name),
    ].join('\n');
    final busy =
        member.status == MemberStatus.working ||
        member.status == MemberStatus.needsYou;
    Widget dot = Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0xFF101418), width: 1.5),
        boxShadow: busy
            ? [BoxShadow(color: color.withValues(alpha: 0.7), blurRadius: 6)]
            : null,
      ),
    );
    if (busy && cosmicMotion(context)) {
      dot = dot
          .animate(onPlay: (c) => c.repeat(reverse: true))
          .scaleXY(
            begin: 0.8,
            end: 1.2,
            duration: 900.ms,
            curve: Curves.easeInOut,
          );
    }
    return Semantics(
      button: true,
      selected: selected,
      label: '${member.name}, $status',
      excludeSemantics: true,
      child: Tooltip(
        message: tip,
        waitDuration: const Duration(milliseconds: 500),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.fromLTRB(6, 5, 10, 5),
            constraints: const BoxConstraints(maxWidth: 170),
            decoration: BoxDecoration(
              color: selected
                  ? AppColors.brandViolet.withValues(alpha: 0.22)
                  : Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected
                    ? AppColors.brandViolet.withValues(alpha: 0.8)
                    : color.withValues(
                        alpha: member.status == MemberStatus.ready
                            ? 0.18
                            : 0.45,
                      ),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 30,
                  height: 30,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: 0,
                        top: 0,
                        child: TeamMemberMark(member: member),
                      ),
                      Positioned(right: 0, bottom: 0, child: dot),
                    ],
                  ),
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        member.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        member.active > 1
                            ? '$status · ${member.active}'
                            : status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: member.status == MemberStatus.ready
                              ? AppColors.textTertiary
                              : color,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
