import '../../../core/widgets/heading_semantics.dart';
import '../phone_messages.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_contrast.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../phone_session_client.dart';
import 'phone_session_models.dart';
import 'phone_session_providers.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Le skill del progetto della chat, per «Usa». La persona sceglie una skill
/// e il foglio torna il suo corpo: chi l'ha aperto lo mette nel campo di
/// scrittura. Nessun invio da qui.
class PhoneSkillsSheet extends ConsumerStatefulWidget {
  final String project;

  const PhoneSkillsSheet({super.key, required this.project});

  @override
  ConsumerState<PhoneSkillsSheet> createState() => _PhoneSkillsSheetState();
}

class _PhoneSkillsSheetState extends ConsumerState<PhoneSkillsSheet> {
  AppLocalizations get _t => mounted ? context.l10n : italianL10n;

  List<PhoneSkill>? _skills;
  String? _loadError;
  String? _pickError;
  String? _picking;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loadError = null;
      _skills = null;
    });
    try {
      final result = await ref.read(phoneSessionClientProvider).call(
        'skills.list',
        {'project': widget.project},
      );
      final raw = result['skills'];
      final list = [
        if (raw is List)
          for (final s in raw) ?PhoneSkill.fromJson(s),
      ];
      if (!mounted) return;
      setState(() => _skills = list);
    } on PhoneApiException catch (e) {
      if (mounted) setState(() => _loadError = e.reason);
    }
  }

  Future<void> _use(PhoneSkill skill) async {
    setState(() {
      _picking = skill.name;
      _pickError = null;
    });
    try {
      final result = await ref.read(phoneSessionClientProvider).call(
        'skills.get',
        {'project': widget.project, 'name': skill.name},
      );
      final body = PhoneSkillBody.fromJson(result);
      if (body == null) {
        throw PhoneApiException('badReply', _t.pskOdd);
      }
      if (!mounted) return;
      Navigator.of(context).pop(body);
    } on PhoneApiException catch (e) {
      if (mounted) {
        setState(() {
          _picking = null;
          _pickError = phoneActionFailureText(e, _t);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final skills = _skills;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            HeadingSemantics(
              level: 2,
              child: Text(
                context.l10n.pskTitle,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              context.l10n.pskHint,
              style: TextStyle(fontSize: 13.5, color: hudMuted(context, 0.75)),
            ),
            const SizedBox(height: 12),
            if (_pickError != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _pickError!,
                  style: const TextStyle(color: HudTheme.amber, fontSize: 14),
                ),
              ),
            Flexible(child: _body(skills)),
          ],
        ),
      ),
    );
  }

  Widget _body(List<PhoneSkill>? skills) {
    if (_loadError != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _loadError!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, height: 1.4),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            key: const ValueKey('phone.skills.retry'),
            onPressed: _load,
            icon: const Icon(AppIcons.refresh, size: 20),
            label: Text(context.l10n.commonRetry),
          ),
        ],
      );
    }
    if (skills == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: CircularProgressIndicator(),
        ),
      );
    }
    if (skills.isEmpty) {
      return Text(
        context.l10n.pskNone,
        style: TextStyle(
          fontSize: 15,
          height: 1.4,
          color: hudMuted(context, 0.8),
        ),
      );
    }
    return ListView(
      shrinkWrap: true,
      children: [
        for (final s in skills)
          Semantics(
            button: true,
            label: s.description.isEmpty
                ? s.name
                : '${s.name}: ${s.description}',
            onTap: _picking == null ? () => _use(s) : null,
            child: ExcludeSemantics(
              child: ListTile(
                key: ValueKey('phone.skill.${s.name}'),
                minTileHeight: 56,
                leading: const Icon(AppIcons.bookOpen, color: HudTheme.accent),
                title: Text(
                  s.name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: s.description.isEmpty
                    ? null
                    : Text(
                        s.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: hudMuted(context, 0.8)),
                      ),
                trailing: _picking == s.name
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
                onTap: _picking == null ? () => _use(s) : null,
              ),
            ),
          ),
      ],
    );
  }
}
