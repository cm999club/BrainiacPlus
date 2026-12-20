/// The key of the encrypted copy (spec 2026-11-23-env-github, §6.5):
/// create it (shown once, «Fatto» only after «L'ho conservata»), paste the
/// one made on another PC, or show it again to save it.
library;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/services/env_vault/age_cli.dart';
import '../../../../core/services/env_vault/env_vault_key_store.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import 'env_vault_ops.dart';

enum VaultKeyMode { create, paste, show }

const _small = TextStyle(fontSize: 12);
const _mono = TextStyle(fontFamily: 'monospace', fontSize: 12);

/// What the person reads beside a new key, in Italian
/// ([AppLocalizations.vaultKeyWarning] on screen).
const String kVaultKeyWarning =
    'È la password della copia cifrata. Senza, la copia non si apre più: '
    'conservala fuori da questo PC (gestore di password, o su carta). Chi '
    'la ha, e vede il repo, legge il .env.';

/// True when a key was created or saved. With [VaultKeyMode.create] and
/// [copyExists], a first step says that the copy already there will not
/// open with a new key.
Future<bool> showEnvVaultKeyDialog(
  BuildContext context, {
  required EnvVaultOps ops,
  required VaultKeyMode mode,
  bool copyExists = false,
}) async =>
    await showRoomDialog<bool>(
      context,
      barrierDismissible: mode != VaultKeyMode.create,
      builder: (_) => _KeyDialog(ops: ops, mode: mode, copyExists: copyExists),
    ) ??
    false;

class _KeyDialog extends StatefulWidget {
  const _KeyDialog({
    required this.ops,
    required this.mode,
    required this.copyExists,
  });

  final EnvVaultOps ops;
  final VaultKeyMode mode;
  final bool copyExists;

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  late bool _confirmed = !widget.copyExists;
  bool _working = false;
  AgeIdentity? _identity;
  String? _error;

  /// Why the key was not created, in the language of the build (the
  /// creation can end inside initState).
  String Function(AppLocalizations t)? _createError;
  bool _kept = false;
  bool _revealed = false;
  final TextEditingController _pasted = TextEditingController();

  /// A new key on screen and not yet kept (post-merge review F9): as the
  /// dialog's «dirty», a jump from anywhere (voice, phone, «Esci») asks
  /// first, like ✕ and Esc refuse.
  final ValueNotifier<bool> _unkept = ValueNotifier(false);

  void _setKept(bool kept) {
    setState(() => _kept = kept);
    _unkept.value = _identity != null && !_kept;
  }

  @override
  void initState() {
    super.initState();
    if (widget.mode == VaultKeyMode.create && _confirmed) _create();
  }

  @override
  void dispose() {
    _pasted.dispose();
    _unkept.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    setState(() {
      _confirmed = true;
      _working = true;
    });
    // A key is being made: a jump asks from now (review of 7a8aa9c6,
    // vault-f9-question-words), not only once it is shown.
    _unkept.value = true;
    String Function(AppLocalizations t)? error;
    AgeIdentity? identity;
    try {
      identity = await widget.ops.createKey();
    } on KeyAlreadyThere {
      error = (t) => t.vaultKeyThere;
    } on AgeMissing {
      error = (t) => t.vaultAgeMissing;
    } on AgeFailed catch (e) {
      error = (_) => e.line;
    } catch (_) {
      error = (t) => t.vaultKeyNotCreated;
    }
    if (!mounted) return;
    setState(() {
      _working = false;
      _identity = identity;
      _createError = error;
    });
    _unkept.value = identity != null && !_kept;
  }

  Future<void> _save() async {
    setState(() => _working = true);
    final ops = widget.ops;
    if (ops is ProcessEnvVaultOps) ops.l10n = context.l10n;
    final why = await ops.importKey(_pasted.text);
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

  Future<void> _copy(String key) => Clipboard.setData(ClipboardData(text: key));

  /// What «Scartare le modifiche?» says over this dialog (review of
  /// 7a8aa9c6, vault-f9-question-words): the key is on this PC already, and
  /// closing loses only the moment to keep it somewhere else.
  String get _leaveWords => _working
      ? context.l10n.vaultCreatingClose
      : context.l10n.vaultCreatedClose;

  @override
  Widget build(BuildContext context) => switch (widget.mode) {
    VaultKeyMode.create => _createDialog(),
    VaultKeyMode.paste => _pasteDialog(),
    VaultKeyMode.show => _showDialog(),
  };

  Widget _createDialog() {
    if (!_confirmed) {
      return RoomDialog(
        title: context.l10n.vaultNewKeyTitle,
        icon: AppIcons.warning,
        iconColor: Colors.amber,
        ctrlEnter: false,
        // The same dialog state carries on into «La tua chiave»: its guard
        // is registered from here.
        dirty: _unkept,
        discardMessage: _leaveWords,
        body: [Text(context.l10n.vaultNewKeyBody, style: _small)],
        cancel: RoomAction(
          key: const ValueKey('env-vault-key-cancel'),
          label: context.l10n.commonCancel,
          onPressed: () => roomClose<bool>(context, false),
        ),
        primary: RoomAction(
          key: const ValueKey('env-vault-create-anyway'),
          label: context.l10n.vaultCreateAnyway,
          tone: RoomActionTone.primary,
          onPressed: _create,
        ),
      );
    }
    final identity = _identity;
    return RoomDialog(
      title: context.l10n.vaultYourKeyTitle,
      icon: AppIcons.key,
      size: RoomDialogSize.wide,
      ctrlEnter: false,
      dirty: _unkept,
      discardMessage: _leaveWords,
      // A key shown and not yet kept: ✕, Esc and a click outside would
      // lose it (spec §6.5). «Fatto» after «L'ho conservata» is the way out.
      locked: _working || (identity != null && !_kept),
      body: [
        if (_working)
          Text(context.l10n.vaultCreatingKey, style: _small)
        else if (identity == null)
          Text(
            _createError?.call(context.l10n) ?? context.l10n.vaultKeyNotCreated,
            style: const TextStyle(color: Colors.redAccent, fontSize: 12),
          )
        else ...[
          SelectableText(
            identity.secretKey,
            key: const ValueKey('env-vault-key-text'),
            style: _mono,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('env-vault-copy'),
              onPressed: () => _copy(identity.secretKey),
              icon: const Icon(AppIcons.copy, size: 16),
              label: Text(context.l10n.vaultCopy),
            ),
          ),
          Text(context.l10n.vaultKeyWarning, style: _small),
          const SizedBox(height: 6),
          Row(
            children: [
              Checkbox(
                key: const ValueKey('env-vault-kept'),
                value: _kept,
                onChanged: (v) => _setKept(v ?? false),
              ),
              Text(context.l10n.vaultKept, style: _small),
            ],
          ),
        ],
      ],
      primary: identity == null
          ? RoomAction(
              key: const ValueKey('env-vault-done'),
              label: context.l10n.commonClose,
              onPressed: _working
                  ? null
                  : () => roomClose<bool>(context, false),
            )
          : RoomAction(
              key: const ValueKey('env-vault-done'),
              label: context.l10n.vaultDone,
              tone: RoomActionTone.primary,
              why: _kept ? null : context.l10n.vaultTickKept,
              onPressed: _kept ? () => roomClose<bool>(context, true) : null,
            ),
    );
  }

  Widget _pasteDialog() => RoomDialog(
    title: context.l10n.vaultHaveKey,
    icon: AppIcons.key,
    locked: _working,
    body: [
      Text(context.l10n.vaultPasteSecret, style: _small),
      TextField(
        key: const ValueKey('env-vault-paste'),
        controller: _pasted,
        obscureText: true,
        style: _mono,
        decoration: InputDecoration(labelText: context.l10n.vaultKeyLabel),
        onSubmitted: (_) => _save(),
      ),
      if (_error case final why?)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            why,
            style: const TextStyle(color: Colors.redAccent, fontSize: 12),
          ),
        ),
    ],
    cancel: RoomAction(
      key: const ValueKey('env-vault-key-cancel'),
      label: context.l10n.commonCancel,
      onPressed: _working ? null : () => roomClose<bool>(context, false),
    ),
    primary: RoomAction(
      key: const ValueKey('env-vault-save'),
      label: context.l10n.commonSave,
      tone: RoomActionTone.primary,
      onPressed: _working ? null : _save,
    ),
  );

  Widget _showDialog() {
    final line = widget.ops.keyLine();
    return RoomDialog(
      title: context.l10n.vaultYourKeyTitle,
      icon: AppIcons.key,
      size: RoomDialogSize.wide,
      body: [
        if (line == null)
          Text(context.l10n.vaultNoKeyOnPc, style: _small)
        else ...[
          SelectableText(
            _revealed ? line : 'AGE-SECRET-KEY-1••••••••',
            key: const ValueKey('env-vault-key-text'),
            style: _mono,
          ),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                key: const ValueKey('env-vault-reveal'),
                onPressed: () => setState(() => _revealed = !_revealed),
                icon: Icon(
                  _revealed ? AppIcons.visibilityOff : AppIcons.visibilityOn,
                  size: 16,
                ),
                label: Text(
                  _revealed ? context.l10n.commonHide : context.l10n.commonShow,
                ),
              ),
              TextButton.icon(
                key: const ValueKey('env-vault-copy'),
                onPressed: () => _copy(line),
                icon: const Icon(AppIcons.copy, size: 16),
                label: Text(context.l10n.vaultCopy),
              ),
            ],
          ),
          Text(context.l10n.vaultKeyWarning, style: _small),
        ],
      ],
      primary: RoomAction(
        key: const ValueKey('env-vault-done'),
        label: context.l10n.commonClose,
        onPressed: () => roomClose<bool>(context, false),
      ),
    );
  }
}
