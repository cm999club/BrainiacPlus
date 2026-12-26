import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/project_recipes/project_outcome.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../core/widgets/outcomes/outcome_card.dart';
import '../../../core/widgets/outcomes/outcome_words.dart';
import 'phone_project_gallery.dart';
import 'phone_uploads.dart';
import 'phone_uploads_screen.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Il computer lo sta creando: cosa, e a che punto è.
class PhoneMakingStep extends StatelessWidget {
  final ProjectOutcome outcome;
  final PhoneIdea idea;
  final String name;
  final PhoneCreationRunning state;

  const PhoneMakingStep({
    super.key,
    required this.outcome,
    required this.idea,
    required this.name,
    required this.state,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final step = state.waiting ? t.pnpWaitingLink : state.step;
    return Center(
      child: SingleChildScrollView(
        key: const ValueKey('phone.newProject.making'),
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: OutcomeStage(
                outcome: outcome,
                height: 200,
                padding: const EdgeInsets.all(18),
                aspect: outcome.aspectOf(idea.choices),
                title: name,
              ),
            ),
            const SizedBox(height: 26),
            Semantics(
              header: true,
              child: Text(
                t.pnpCreating,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 18),
            LinearProgressIndicator(
              key: const ValueKey('phone.newProject.progress'),
              value: state.waiting ? null : state.progress,
              minHeight: 6,
              borderRadius: BorderRadius.circular(3),
              color: Neon.orange,
              backgroundColor: Colors.white12,
            ),
            const SizedBox(height: 14),
            Text(
              step ?? '',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 15),
            ),
            const SizedBox(height: 6),
            Text(
              // Una cartella di file è pronta in un attimo: solo il codice
              // dà il tempo di andarsene.
              outcome.creative ? '' : t.pnpCanLeave,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 13.5,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pronto: il materiale sta già partendo, e si comincia a chiedere.
class PhoneMadeStep extends ConsumerWidget {
  final ProjectOutcome outcome;
  final PhoneCreationDone made;

  /// Una richiesta all'assistente sta partendo.
  final bool asking;

  /// Tocca una delle prime richieste: si apre la chat.
  final ValueChanged<String> onAsk;
  final VoidCallback onOpen;

  const PhoneMadeStep({
    super.key,
    required this.outcome,
    required this.made,
    required this.asking,
    required this.onAsk,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final requests = made.agent
        ? const <String>[]
        : outcome.firstRequestsIn(t).take(3).toList();
    return Column(
      children: [
        Expanded(
          child: ListView(
            key: const ValueKey('phone.newProject.made'),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            children: [
              const Center(child: _DoneBurst()),
              const SizedBox(height: 14),
              Semantics(
                header: true,
                child: Text(
                  t.pnpOnComputer(made.name),
                  key: const ValueKey('phone.newProject.done'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    height: 1.15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (made.agent) ...[
                const SizedBox(height: 10),
                Text(
                  t.pnpAgentStarted,
                  key: const ValueKey('phone.newProject.agent'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 15,
                    height: 1.4,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              _files(context, ref),
              if (requests.isNotEmpty) ...[
                const SizedBox(height: 22),
                Text(
                  t.pnpWhatNow,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                for (final (i, request) in requests.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _Row(
                      key: ValueKey('phone.newProject.ask.$i'),
                      icon: AppIcons.sparkles,
                      color: Neon.orange,
                      text: request,
                      onTap: asking ? null : () => onAsk(request),
                    ),
                  ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
          child: NeonButton(
            key: const ValueKey('phone.newProject.open'),
            label: t.pnpOpenProject,
            icon: AppIcons.arrowRight,
            busy: asking,
            onPressed: onOpen,
          ),
        ),
      ],
    );
  }

  /// Il materiale mandato con l'idea, dal vivo; senza, il modo di mandarlo.
  Widget _files(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final sent = [
      for (final i in ref.watch(phoneUploadsProvider))
        if (i.project == made.path) i,
    ];
    if (sent.isEmpty) {
      return _Row(
        key: const ValueKey('phone.newProject.sendFiles'),
        icon: AppIcons.upload,
        color: Neon.lilac,
        text: t.pnpSendMore,
        onTap: () => pickAndSendToProject(
          context,
          ref,
          project: made.path,
          projectName: made.name,
        ),
      );
    }
    final going = sent.where((i) => i.active).length;
    final stopped = sent
        .where((i) => i.status == PhoneUploadStatus.failed)
        .length;
    return _Row(
      key: const ValueKey('phone.newProject.files'),
      icon: going == 0 && stopped == 0 ? AppIcons.check : AppIcons.upload,
      color: stopped > 0 ? Neon.peach : Neon.lilac,
      text: stopped > 0
          ? t.pnpFilesStopped(stopped)
          : going > 0
          ? t.pnpFilesGoing(going)
          : t.pnpFilesThere(sent.length),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const PhoneUploadsScreen()),
      ),
    );
  }
}

/// Una riga che si tocca, intera.
class _Row extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;
  final VoidCallback? onTap;

  const _Row({
    super.key,
    required this.icon,
    required this.color,
    required this.text,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const shape = BorderRadius.all(Radius.circular(16));
    return MergeSemantics(
      child: Material(
        color: Color.alphaBlend(Neon.lilac.withValues(alpha: 0.1), Neon.night),
        shape: RoundedRectangleBorder(
          borderRadius: shape,
          side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: shape,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
              child: Row(
                children: [
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      text,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        height: 1.35,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Icon(
                    AppIcons.chevronRight,
                    size: 18,
                    color: Colors.white54,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Il segno di spunta che si accende, con un anello che si allarga.
class _DoneBurst extends StatefulWidget {
  const _DoneBurst();

  @override
  State<_DoneBurst> createState() => _DoneBurstState();
}

class _DoneBurstState extends State<_DoneBurst>
    with SingleTickerProviderStateMixin {
  late final _ring = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  @override
  void dispose() {
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = cosmicMotion(context);
    if (motion && !_ring.isAnimating) _ring.repeat();
    if (!motion && _ring.isAnimating) _ring.stop();
    return SizedBox(
      width: 110,
      height: 110,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: _ring,
            builder: (context, _) => Opacity(
              opacity: _ring.isAnimating ? (1 - _ring.value) : 0,
              child: Transform.scale(
                scale: 0.7 + 0.8 * _ring.value,
                child: Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Neon.orange, width: 2),
                  ),
                ),
              ),
            ),
          ),
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Neon.orange, Neon.coral],
              ),
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: Neon.orange.withValues(alpha: 0.7),
                  blurRadius: 40,
                ),
              ],
            ),
            child: Icon(
              AppIcons.check,
              size: 38,
              color: Neon.night,
              semanticLabel: context.l10n.gwDone,
            ),
          ),
        ],
      ),
    );
  }
}
