/// «Ripristina il .env…» (spec 2026-11-23-env-github, §6.6): the copy is
/// decrypted in memory, its names are compared with the `.env`, and the
/// person confirms what comes back, what changes and what goes. Names
/// only: values stay behind «Mostra» in the panel.
library;

import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/services/env_vault/age_cli.dart';
import '../../../../core/services/env_vault/env_vault.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import 'env_vault_ops.dart';

const _small = TextStyle(fontSize: 12);

/// True when the `.env` was written from the copy.
Future<bool> showEnvVaultRestoreDialog(
  BuildContext context, {
  required EnvVaultOps ops,
  required String projectPath,
}) async =>
    await showRoomDialog<bool>(
      context,
      builder: (_) => _RestoreDialog(ops: ops, projectPath: projectPath),
    ) ??
    false;

class _RestoreDialog extends StatefulWidget {
  const _RestoreDialog({required this.ops, required this.projectPath});

  final EnvVaultOps ops;
  final String projectPath;

  @override
  State<_RestoreDialog> createState() => _RestoreDialogState();
}

class _RestoreDialogState extends State<_RestoreDialog> {
  VaultOpened? _opened;
  String? _error;

  /// Why the copy did not open, in the language of the build (opening
  /// can end inside initState).
  String Function(AppLocalizations t)? _openError;
  bool _working = true;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    VaultOpened? opened;
    String Function(AppLocalizations t)? error;
    try {
      opened = await widget.ops.open(widget.projectPath);
    } on AgeNoMatch {
      error = (t) => t.vaultKeyNoMatch;
    } on AgeMissing {
      error = (t) => t.vaultAgeMissing;
    } on AgeFailed catch (e) {
      error = (_) => e.line;
    } catch (_) {
      error = (t) => t.vaultCannotOpen;
    }
    if (!mounted) return;
    setState(() {
      _opened = opened;
      _openError = error;
      _working = false;
    });
  }

  Future<void> _restore() async {
    final opened = _opened;
    if (opened == null) return;
    setState(() => _working = true);
    final ops = widget.ops;
    if (ops is ProcessEnvVaultOps) ops.l10n = context.l10n;
    final why = await ops.restore(widget.projectPath, opened);
    if (!mounted) return;
    if (why == null) {
      roomClose<bool>(context, true);
      return;
    }
    setState(() {
      _working = false;
      _error = why;
    });
  }

  /// The copy holds exactly the `.env`'s bytes: nothing to restore.
  static bool _sameFile(VaultOpened o) =>
      o.envExists && o.diff.isEmpty && sameBytes(o.plaintext, o.envBytes);

  List<Widget> _lines(VaultOpened o) {
    final d = o.diff;
    if (!o.envExists) {
      final n = d.back.length;
      return [Text(context.l10n.vaultCreatesEnv(n), style: _small)];
    }
    if (d.isEmpty) {
      // «Uguale» is byte for byte (post-merge review F10): the same names
      // and values with other comments, spaces or order still differ.
      return [
        Text(
          _sameFile(o)
              ? context.l10n.vaultCopySame
              : context.l10n.vaultSameNames,
          style: _small,
        ),
      ];
    }
    return [
      if (d.back.isNotEmpty)
        Text(context.l10n.vaultBack(d.back.join(', ')), style: _small),
      if (d.changed.isNotEmpty)
        Text(context.l10n.vaultChange(d.changed.join(', ')), style: _small),
      if (d.gone.isNotEmpty)
        Text(
          context.l10n.vaultGone(d.gone.join(', ')),
          style: const TextStyle(color: Colors.amber, fontSize: 12),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final opened = _opened;
    final losing = opened != null && opened.diff.gone.isNotEmpty;
    return RoomDialog(
      title: context.l10n.vaultRestoreTitle,
      icon: AppIcons.download,
      ctrlEnter: false,
      locked: _working && opened != null,
      body: [
        if (_working && opened == null)
          Text(context.l10n.vaultOpening, style: _small)
        else if (opened != null)
          ..._lines(opened),
        if (_error ?? _openError?.call(context.l10n) case final why?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              why,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
          ),
      ],
      // Once «Ripristina» runs the .env is being written: «Annulla» would
      // close as if nothing happened (post-merge review F5).
      cancel: RoomAction(
        key: const ValueKey('env-vault-restore-cancel'),
        label: context.l10n.commonCancel,
        onPressed: _working ? null : () => roomClose<bool>(context, false),
      ),
      primary: RoomAction(
        key: const ValueKey('env-vault-restore-go'),
        label: context.l10n.vaultRestoreAction,
        tone: losing ? RoomActionTone.danger : RoomActionTone.primary,
        onPressed: opened == null || _working || _sameFile(opened)
            ? null
            : _restore,
      ),
    );
  }
}
