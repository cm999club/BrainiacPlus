import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../automation/services/cron_schedule.dart';
import '../../../core/window/page_title.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../phone_messages.dart';
import '../phone_session_client.dart';
import '../projects/phone_session_providers.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Un'attività nuova per il PC. Nasce in pausa: la accende chi è davanti al
/// computer. Il PC rifiuta da sé ciò che non regge, e il motivo arriva qui.
class PhoneAutomationForm extends ConsumerStatefulWidget {
  const PhoneAutomationForm({super.key});

  @override
  ConsumerState<PhoneAutomationForm> createState() =>
      _PhoneAutomationFormState();
}

class _PhoneAutomationFormState extends ConsumerState<PhoneAutomationForm> {
  final _name = TextEditingController();
  final _instruction = TextEditingController();
  final _schedule = TextEditingController();
  var _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // «Crea» si accende quando nome e istruzione ci sono.
    _name.addListener(_changed);
    _instruction.addListener(_changed);
  }

  void _changed() => setState(() {});

  bool get _ready =>
      _name.text.trim().isNotEmpty && _instruction.text.trim().isNotEmpty;

  @override
  void dispose() {
    _name.dispose();
    _instruction.dispose();
    _schedule.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await ref.read(phoneSessionClientProvider).call('automations.create', {
        'name': _name.text,
        'instruction': _instruction.text,
        'schedule': _schedule.text,
      });
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(context.l10n.pafCreated)));
      Navigator.of(context).pop(true);
    } on PhoneApiException catch (e) {
      if (mounted) {
        setState(() => _error = phoneActionFailureText(e, context.l10n));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Neon.night,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: PageTitle.inAppBar(child: Text(context.l10n.patNew)),
      ),
      body: CosmicBackdrop(
        focus: const Alignment(0.6, -0.9),
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            TextField(
              key: const ValueKey('phone.auto.name'),
              controller: _name,
              style: const TextStyle(color: Colors.white),
              textInputAction: TextInputAction.next,
              decoration: neonFieldDecoration(label: context.l10n.idName),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('phone.auto.instruction'),
              controller: _instruction,
              minLines: 3,
              maxLines: 8,
              style: const TextStyle(color: Colors.white),
              decoration: neonFieldDecoration(
                label: context.l10n.pafWhat,
              ).copyWith(alignLabelWithHint: true),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('phone.auto.schedule'),
              controller: _schedule,
              style: const TextStyle(color: Colors.white),
              onChanged: (_) => setState(() {}),
              decoration: neonFieldDecoration(
                label: context.l10n.pafWhen,
                helper: context.l10n.pafWhenHint,
              ),
            ),
            // Le pianificazioni più comuni a un tocco: riempiono il campo.
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final cron in _quickSchedules)
                    ActionChip(
                      key: ValueKey('phone.auto.quick.$cron'),
                      label: Text(_capital(describeCron(cron, context.l10n))),
                      onPressed: () => setState(() => _schedule.text = cron),
                      labelStyle: TextStyle(
                        color: _schedule.text.trim() == cron
                            ? Colors.white
                            : Colors.white70,
                        fontSize: 13,
                      ),
                      backgroundColor: _schedule.text.trim() == cron
                          ? Neon.violet.withValues(alpha: 0.45)
                          : Colors.white.withValues(alpha: 0.06),
                      side: BorderSide(
                        color: _schedule.text.trim() == cron
                            ? Neon.violet
                            : Colors.white.withValues(alpha: 0.18),
                      ),
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.all(Radius.circular(8)),
                      ),
                    ),
                ],
              ),
            ),
            // Un cron scritto a mano si rilegge in parole, prima di mandarlo.
            if (_schedule.text.trim().isNotEmpty &&
                !_quickSchedules.contains(_schedule.text.trim()) &&
                _readsAsWords(_schedule.text))
              Padding(
                key: const ValueKey('phone.auto.reads'),
                padding: const EdgeInsets.only(top: 10, left: 4),
                child: Text(
                  context.l10n.pafReads(
                    describeCron(_schedule.text, context.l10n),
                  ),
                  style: const TextStyle(color: Neon.lilac, fontSize: 13),
                ),
              ),
            const SizedBox(height: 16),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _error!,
                  key: const ValueKey('phone.auto.error'),
                  style: const TextStyle(color: HudTheme.amber, fontSize: 14),
                ),
              ),
            FilledButton.icon(
              key: const ValueKey('phone.auto.submit'),
              onPressed: _sending || !_ready ? null : _submit,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(54),
                backgroundColor: Neon.violet,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                // Spento si legge lo stesso sul fondo notte.
                disabledBackgroundColor: Colors.white.withValues(alpha: 0.08),
                disabledForegroundColor: Colors.white.withValues(alpha: 0.5),
              ),
              icon: const Icon(AppIcons.add, size: 20),
              label: Text(
                _sending ? context.l10n.pafCreating : context.l10n.pafCreate,
              ),
            ),
            // Sotto «Crea»: che cosa succede dopo.
            Padding(
              key: const ValueKey('phone.auto.note'),
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 1),
                    child: Icon(AppIcons.info, size: 16, color: Neon.lilac),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.pafNote,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Le pianificazioni a un tocco: ogni giorno alle 8, nei giorni feriali
/// alle 9, ogni lunedì alle 9, ogni ora.
const _quickSchedules = ['0 8 * * *', '0 9 * * 1-5', '0 9 * * 1', '0 * * * *'];

/// Vero se [text] è un cron che si sa dire in parole (non una frase, che
/// il computer legge da sé).
bool _readsAsWords(String text) {
  final fields = text.trim().split(RegExp(r'\s+'));
  return fields.length == 5 && cronHasWords(text);
}

String _capital(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
