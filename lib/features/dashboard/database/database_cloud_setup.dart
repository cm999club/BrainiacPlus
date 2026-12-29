import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/supabase/supabase_cloud.dart';
import '../../../core/theme/app_icons.dart';
import 'database_home.dart';
import 'project_database_provider.dart';
import 'supabase_look.dart';

/// Signing in: Supabase's own page beside it, the key pasted here.
class CloudSignIn extends ConsumerStatefulWidget {
  const CloudSignIn({
    super.key,
    required this.projectPath,
    required this.onTokensPage,
  });

  final String projectPath;

  /// Opens Supabase's page where the key is made; null while it is already
  /// beside this.
  final VoidCallback? onTokensPage;

  @override
  ConsumerState<CloudSignIn> createState() => _CloudSignInState();
}

class _CloudSignInState extends ConsumerState<CloudSignIn> {
  final _token = TextEditingController();

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  void _go() {
    final text = _token.text.trim();
    if (text.isEmpty) return;
    // Not kept on screen, whatever Supabase answers.
    _token.clear();
    unawaited(
      ref.read(projectCloudProvider(widget.projectPath).notifier).signIn(text),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final busy =
        ref.watch(projectCloudProvider(widget.projectPath)).work != null;
    return DbCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Align(
            alignment: AlignmentDirectional.centerStart,
            child: SupabaseSymbol(size: 36),
          ),
          const SizedBox(height: 14),
          DbHeading(t.pdbSignInTitle),
          const SizedBox(height: 12),
          for (final (i, s) in [
            t.pdbSignInStep1,
            t.pdbSignInStep2,
            t.pdbSignInStep3,
          ].indexed) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 22,
                  child: DbText('${i + 1}.', color: SupabaseLook.green),
                ),
                Expanded(child: DbText(s)),
              ],
            ),
            const SizedBox(height: 8),
          ],
          if (widget.onTokensPage != null) ...[
            const SizedBox(height: 4),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                key: const ValueKey('db.tokens-page'),
                onPressed: widget.onTokensPage,
                icon: const Icon(AppIcons.externalLink, size: 15),
                label: Text(t.pdbTokensPage),
              ),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('db.token'),
            controller: _token,
            enabled: !busy,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            onSubmitted: (_) => _go(),
            style: const TextStyle(color: SupabaseLook.light, fontSize: 13.5),
            decoration: InputDecoration(
              labelText: t.pdbToken,
              hintText: 'sbp_…',
              filled: true,
              fillColor: SupabaseLook.page,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            key: const ValueKey('db.signin'),
            onPressed: busy ? null : _go,
            icon: const Icon(AppIcons.cloud, size: 16),
            label: Text(t.pdbSignIn),
          ),
          const SizedBox(height: 10),
          DbText(t.pdbTokenKept, dim: true),
        ],
      ),
    );
  }
}

/// Choosing where the project goes to production.
class CloudChooser extends ConsumerWidget {
  const CloudChooser({
    super.key,
    required this.projectPath,
    required this.projectName,
    required this.projects,
    required this.onNew,
  });

  final String projectPath;
  final String projectName;
  final List<CloudProject> projects;
  final VoidCallback onNew;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.l10n;
    final busy = ref.watch(projectCloudProvider(projectPath)).work != null;
    final go = ref.read(projectCloudProvider(projectPath).notifier);
    return DbCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DbHeading(t.pdbChooseTitle),
          const SizedBox(height: 6),
          DbText(t.pdbChooseWhy(projectName), dim: true),
          const SizedBox(height: 14),
          if (projects.isEmpty) DbText(t.pdbNoProjects),
          for (final c in projects) ...[
            Material(
              color: SupabaseLook.page,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
                side: const BorderSide(color: SupabaseLook.line),
              ),
              child: ListTile(
                key: ValueKey('db.cloud.${c.ref}'),
                enabled: !busy,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
                leading: const SupabaseSymbol(size: 20),
                title: DbText(c.name),
                subtitle: DbText(
                  c.region.isEmpty ? c.ref : '${c.region} · ${c.ref}',
                  dim: true,
                ),
                trailing: const Icon(
                  AppIcons.chevronRight,
                  size: 16,
                  color: SupabaseLook.muted,
                ),
                onTap: () => unawaited(go.choose(c)),
              ),
            ),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('db.cloud.new'),
              onPressed: onNew,
              icon: const Icon(AppIcons.add, size: 15),
              label: Text(t.pdbNewProject),
            ),
          ),
          const SizedBox(height: 8),
          DbText(t.pdbNewProjectWhy, dim: true),
          const SizedBox(height: 8),
          DatabaseAccount(projectPath: projectPath, change: false),
        ],
      ),
    );
  }
}
