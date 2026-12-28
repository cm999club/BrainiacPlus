import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../platform/docker_locator.dart';
import '../../platform/host_os.dart';
import '../../platform/package_service.dart';
import '../../platform/system_install.dart';
import '../../platform/system_installer.dart';
import '../../platform/system_open.dart';
import '../../platform/user_home.dart';
import '../../setup/io/setup_machine.dart';
import '../../theme/app_icons.dart';
import '../dialogs/room_dialog.dart';

/// The installer of this system. Tests override it.
final systemInstallerProvider = Provider<SystemInstaller>((ref) {
  final os = ref.watch(hostOsProvider);
  return SystemInstaller(
    os: os,
    docker: () => SetupMachine(
      home: userHomeDir() ?? '',
      os: os,
      // Docker needs none of the first run's files.
      asset: (_) async => '',
    ).installDocker(),
  );
});

/// Whether Docker's own binary is where this system keeps it. Read again
/// after an install (`ref.invalidate`). Tests override it.
final dockerPresentProvider = Provider<bool>(
  (ref) => dockerCandidates(
    os: ref.watch(hostOsProvider),
  ).any((p) => File(p).existsSync()),
);

/// True while an install runs: one at a time for the whole app (two
/// package managers at once step on each other's locks).
final systemInstallRunningProvider = StateProvider<bool>((ref) => false);

/// The name a person knows each package manager by.
String installManagerName(InstallVia via) => switch (via) {
  InstallVia.apt || InstallVia.aptDocker => 'apt',
  InstallVia.brew || InstallVia.brewCask => 'Homebrew',
  InstallVia.winget => 'winget',
  InstallVia.page => '',
};

/// What a button that installs [ids] should offer on this system.
class InstallOffer {
  const InstallOffer({required this.recipe, required this.reason});

  /// One recipe for all of [ids], runnable or a page; null when this
  /// system has no way to get them.
  final InstallRecipe? recipe;

  /// Why the app can't run it here (no Homebrew, no winget); null when a
  /// click installs.
  final String? reason;

  bool get canRun => recipe != null && recipe!.runnable && reason == null;
  bool get isPage => recipe?.via == InstallVia.page;
}

/// The offer for [ids]: a runnable recipe, a page (one tool only), or none.
InstallOffer installOfferFor(SystemInstaller installer, List<String> ids) {
  final combined = installer.recipeFor(ids);
  if (combined != null) {
    return InstallOffer(
      recipe: combined,
      reason: installer.unavailableReason(combined),
    );
  }
  if (ids.length == 1) {
    final page = installRecipeFor(ids.single, installer.os);
    if (page != null) return InstallOffer(recipe: page, reason: null);
  }
  return const InstallOffer(recipe: null, reason: null);
}

/// Asks with the exact command on screen, installs, and returns how it
/// ended; null when the person said no, another install is running, or
/// the offer was a page (opened in the browser).
Future<PackageActionResult?> runSystemInstall(
  BuildContext context,
  WidgetRef ref, {
  required List<String> ids,
  required String name,
}) async {
  final installer = ref.read(systemInstallerProvider);
  final offer = installOfferFor(installer, ids);
  final recipe = offer.recipe;
  if (recipe == null) return null;
  if (offer.isPage) {
    await openWithSystem(recipe.url!);
    return null;
  }
  if (offer.reason != null) {
    return PackageActionResult(ok: false, message: offer.reason!);
  }
  final l10n = context.l10n;
  final yes = await roomConfirm(
    context,
    title: l10n.sysInstallTitle(name),
    body: l10n.sysInstallBody,
    // Under the body, whose text starts 4 px in.
    detail: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText(
            recipe.command ?? '',
            key: const ValueKey('sys-install.command'),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          ),
          if (recipe.via == InstallVia.aptDocker)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                l10n.sysInstallDockerGroup,
                key: const ValueKey('sys-install.docker-group'),
                style: const TextStyle(fontSize: 13, height: 1.4),
              ),
            ),
        ],
      ),
    ),
    icon: AppIcons.download,
    dialogKey: const ValueKey('sys-install.dialog'),
    keepKey: const ValueKey('sys-install.cancel'),
    keepLabel: l10n.commonCancel,
    go: RoomAction(
      key: const ValueKey('sys-install.confirm'),
      label: l10n.commonInstall,
      icon: AppIcons.download,
      onPressed: () {},
    ),
  );
  if (!yes) return null;
  final running = ref.read(systemInstallRunningProvider.notifier);
  if (running.state) return null;
  running.state = true;
  try {
    return await installer.run(recipe);
  } finally {
    running.state = false;
  }
}
