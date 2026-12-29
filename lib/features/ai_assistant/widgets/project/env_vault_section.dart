/// The «COPIA CIFRATA NEL REPO» section of «Variabili d'ambiente» (spec
/// 2026-11-23-env-github, §6.6 and §6.9): whether the project's `.env.age`
/// matches the `.env`, and what can be done about it. A view: the panel
/// holds the state and the actions.
library;

import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/services/env_vault/env_vault.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/glass/glass_kit.dart';

const _small = TextStyle(fontSize: 13, height: 1.4);
const _amber = TextStyle(color: GlassInk.warn, fontSize: 12);
const _title = TextStyle(fontSize: 14, fontWeight: FontWeight.w700);

class EnvVaultSection extends StatelessWidget {
  const EnvVaultSection({
    super.key,
    required this.status,
    required this.loading,
    this.notice,
    this.isPublic,
    required this.onInstall,
    required this.onCreateKey,
    required this.onImportKey,
    required this.onShowKey,
    required this.onRefresh,
    required this.onRestore,
    required this.onReplace,
  });

  final VaultStatus? status;
  final bool loading;

  /// What the last refresh left to say.
  final String? notice;

  /// The project's GitHub repo is public (null: unknown or none).
  final bool? isPublic;

  final VoidCallback onInstall;
  final VoidCallback onCreateKey;
  final VoidCallback onImportKey;
  final VoidCallback onShowKey;
  final VoidCallback onRefresh;
  final VoidCallback onRestore;
  final VoidCallback onReplace;

  @override
  Widget build(BuildContext context) {
    final s = status;
    final t = context.l10n;
    return GlassSection(
      key: const ValueKey('env-vault-section'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t.vaultSectionTitle, style: _title),
          const SizedBox(height: 10),
          if (s == null || loading)
            Text(t.vaultReading, style: _small)
          else
            ..._body(s, t),
          if (isPublic == true)
            Text(
              t.vaultPublic,
              key: const ValueKey('env-vault-public'),
              style: _amber,
            ),
          if (notice case final n?) Text(n, style: _amber),
        ],
      ),
    );
  }

  Widget _button(
    String key,
    String label,
    IconData icon,
    VoidCallback onPressed,
  ) => GlassButton(
    key: ValueKey(key),
    label: label,
    icon: icon,
    onPressed: onPressed,
  );

  Widget _keyButton(AppLocalizations t) =>
      _button('env-vault-key', t.vaultYourKey, AppIcons.key, onShowKey);

  Widget _restoreButton(AppLocalizations t) => _button(
    'env-vault-restore',
    t.vaultRestore,
    AppIcons.download,
    onRestore,
  );

  Widget _actions(List<Widget> buttons) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Wrap(spacing: 8, runSpacing: 8, children: buttons),
  );

  List<Widget> _body(VaultStatus s, AppLocalizations t) {
    switch (s.state) {
      case VaultState.ageMissing:
        return [
          Text(s.error ?? t.vaultAgeNeeded, style: _small),
          _actions([
            _button(
              'env-vault-install',
              t.vaultInstallAge,
              AppIcons.download,
              onInstall,
            ),
          ]),
        ];
      case VaultState.noKey:
        final import = _button(
          'env-vault-import-key',
          t.vaultHaveKey,
          AppIcons.key,
          onImportKey,
        );
        if (s.copyExists) {
          return [
            Text(t.vaultPasteExisting, style: _small),
            _actions([
              import,
              _button(
                'env-vault-create-key',
                t.vaultCreateNewKey,
                AppIcons.add,
                onCreateKey,
              ),
            ]),
          ];
        }
        return [
          Text(t.vaultNoKeyHere, style: _small),
          _actions([
            _button(
              'env-vault-create-key',
              t.vaultCreateYourKey,
              AppIcons.add,
              onCreateKey,
            ),
            import,
          ]),
        ];
      case VaultState.noCopy:
        return [
          Text(t.vaultNoCopy, style: _small),
          _actions([
            _button(
              'env-vault-refresh',
              t.vaultCreateCopy,
              AppIcons.shieldCheck,
              onRefresh,
            ),
            _keyButton(t),
          ]),
        ];
      case VaultState.same:
        return [
          Text(
            '${t.vaultSame}${s.needsCommit ? t.vaultNeedsCommit : ''}',
            style: _small,
          ),
          _actions([_keyButton(t)]),
        ];
      case VaultState.differs:
        final n = s.diff?.count ?? 0;
        return [
          Text(
            // The same names and values in other bytes (post-merge review
            // F10): a comment, a blank line, another order.
            n == 0 ? t.vaultDiffersFormat : t.vaultDiffers(n),
            style: _small,
          ),
          _actions([
            _button(
              'env-vault-refresh',
              t.envUpdate,
              AppIcons.refresh,
              onRefresh,
            ),
            _restoreButton(t),
            _keyButton(t),
          ]),
        ];
      case VaultState.noEnv:
        // A .env that is a link is there; a restore would refuse it
        // (post-merge review vault-8).
        if (s.envIsLink) {
          return [
            Text(t.vaultEnvLinkNoFollow, style: _amber),
            _actions([_keyButton(t)]),
          ];
        }
        return [
          Text(t.vaultNoEnvShort, style: _small),
          _actions([_restoreButton(t), _keyButton(t)]),
        ];
      case VaultState.foreignKey:
        return [
          Text(t.vaultForeign, style: _amber),
          _actions([
            if (s.envExists)
              _button(
                'env-vault-replace',
                t.vaultReplaceWithYours,
                AppIcons.refresh,
                onReplace,
              ),
            _keyButton(t),
          ]),
        ];
      case VaultState.invalidCopy:
        return [
          Text(
            t.vaultInvalidNoTouch,
            style: const TextStyle(color: GlassInk.danger, fontSize: 12),
          ),
          _actions([_keyButton(t)]),
        ];
      case VaultState.failed:
        return [
          Text(
            s.error ?? t.vaultCopyUnreadable,
            style: const TextStyle(color: GlassInk.danger, fontSize: 12),
          ),
          _actions([_keyButton(t)]),
        ];
    }
  }
}
