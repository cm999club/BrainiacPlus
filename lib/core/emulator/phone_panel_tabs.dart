import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'phone_action_confirm.dart';
import 'phone_apps.dart';
import 'phone_destructive.dart';
import 'phone_device.dart';
import 'phone_files.dart';
import 'phone_info.dart';
import 'phone_panel_providers.dart';
import 'phone_shell.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

const _muted = TextStyle(color: Color(0xB3FFFFFF));
const _plain = TextStyle(color: Colors.white);

/// The App tab: the packages of the phone, a search, and what can be done
/// with the one picked. Ferma stops the app's processes, so it asks first;
/// uninstall and clear are in the Comandi tab, behind their confirm.
class PhoneAppsTab extends ConsumerStatefulWidget {
  final PhoneDevice phone;

  const PhoneAppsTab({super.key, required this.phone});

  @override
  ConsumerState<PhoneAppsTab> createState() => _PhoneAppsTabState();
}

class _PhoneAppsTabState extends ConsumerState<PhoneAppsTab> {
  late final PhoneApps _apps;
  final _filter = TextEditingController();
  PackageScope _scope = PackageScope.thirdParty;
  List<String>? _all;
  String? _selected;
  String? _message;

  @override
  void initState() {
    super.initState();
    _apps = PhoneApps(
      serial: widget.phone.serial,
      run: ref.read(phoneAdbRunProvider),
    );
    _load();
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final scope = _scope;
    final packages = await _apps.listPackages(scope);
    if (!mounted || scope != _scope) return;
    setState(() => _all = packages);
  }

  Future<void> _act(String label, Future<bool> Function(String) action) async {
    final pkg = _selected;
    if (pkg == null) return;
    final ok = await action(pkg);
    if (!mounted) return;
    setState(
      () => _message = ok
          ? context.l10n.paActOk(label, pkg)
          : context.l10n.paActFail(label, pkg),
    );
  }

  /// Ferma: the confirm names the app; a no sends nothing to adb.
  Future<void> _confirmStop() async {
    final pkg = _selected;
    if (pkg == null) return;
    final ok = await confirmPhoneAction(
      context,
      PhoneActionSpec(
        title: context.l10n.paStopQ(pkg),
        target: '${widget.phone.label} (${widget.phone.serial})',
        body: context.l10n.paStopBody,
        irreversible: context.l10n.paStopIrrev,
        goLabel: context.l10n.paStop,
      ),
    );
    if (!ok || !mounted) return;
    await _act(context.l10n.paStopping, (p) => _apps.forceStop(p));
  }

  @override
  Widget build(BuildContext context) {
    final all = _all;
    final shown = all == null
        ? const <String>[]
        : filterPackages(all, _filter.text);
    return Column(
      children: [
        Wrap(
          spacing: 6,
          children: [
            for (final s in PackageScope.values)
              ChoiceChip(
                key: ValueKey('phone-apps.scope.${s.name}'),
                label: Text(_scopeLabel(s)),
                selected: _scope == s,
                onSelected: (_) {
                  setState(() {
                    _scope = s;
                    _all = null;
                    _selected = null;
                  });
                  _load();
                },
              ),
          ],
        ),
        TextField(
          key: const ValueKey('phone-apps.filter'),
          controller: _filter,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: context.l10n.paSearch,
            isDense: true,
          ),
        ),
        Expanded(
          child: all == null
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : ListView.builder(
                  itemCount: shown.length,
                  itemBuilder: (context, i) {
                    final p = shown[i];
                    return TextButton(
                      key: ValueKey('phone-apps.row.$p'),
                      onPressed: () => setState(() {
                        _selected = p;
                        _message = null;
                      }),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          p,
                          overflow: TextOverflow.ellipsis,
                          style: _selected == p
                              ? const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                )
                              : _plain,
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (_selected != null)
          Wrap(
            spacing: 6,
            children: [
              OutlinedButton(
                key: const ValueKey('phone-apps.launch'),
                onPressed: () =>
                    _act(context.l10n.paOpening, (p) => _apps.launch(p)),
                child: Text(context.l10n.paOpen),
              ),
              OutlinedButton(
                key: const ValueKey('phone-apps.stop'),
                onPressed: _confirmStop,
                child: Text(context.l10n.paStop),
              ),
              OutlinedButton(
                key: const ValueKey('phone-apps.path'),
                onPressed: () async {
                  final pkg = _selected;
                  if (pkg == null) return;
                  final paths = await _apps.pmPath(pkg);
                  if (!mounted) return;
                  setState(
                    () => _message = paths.isEmpty
                        ? context.l10n.paNoPath(pkg)
                        : paths.join('\n'),
                  );
                },
                child: Text(context.l10n.paPath),
              ),
            ],
          ),
        if (_message != null)
          Text(_message!, style: _muted, textAlign: TextAlign.center),
      ],
    );
  }

  String _scopeLabel(PackageScope s) => switch (s) {
    PackageScope.thirdParty => context.l10n.paMine,
    PackageScope.system => context.l10n.paSystem,
    PackageScope.all => context.l10n.runsAll,
  };
}

/// The File tab: install an APK, copy a file from the phone, copy a file to
/// it. The paths are typed; only the names of the files go into the messages.
class PhoneFileTab extends ConsumerStatefulWidget {
  final PhoneDevice phone;

  const PhoneFileTab({super.key, required this.phone});

  @override
  ConsumerState<PhoneFileTab> createState() => _PhoneFileTabState();
}

class _PhoneFileTabState extends ConsumerState<PhoneFileTab> {
  late final PhoneFiles _files;
  final _apk = TextEditingController();
  final _pullFrom = TextEditingController();
  final _pullTo = TextEditingController();
  final _pushFrom = TextEditingController();
  final _pushTo = TextEditingController();
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _files = PhoneFiles(
      serial: widget.phone.serial,
      run: ref.read(phoneAdbRunProvider),
    );
  }

  @override
  void dispose() {
    for (final c in [_apk, _pullFrom, _pullTo, _pushFrom, _pushTo]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(
    Future<PhoneFileOutcome> Function(void Function(String)) op,
  ) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final outcome = await op((text) {
      if (mounted) setState(() => _message = text);
    });
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = outcome.message;
    });
  }

  /// Invia. adb replaces a file of the same name on the phone, so the panel
  /// asks first and names the file that will be written. A path that is not
  /// valid goes straight to [_run], which refuses it without calling adb.
  Future<void> _push() async {
    final from = _pushFrom.text.trim();
    final to = _pushTo.text.trim();
    if (isValidLocalPath(from) && isValidPhonePath(to)) {
      final dir = to.endsWith('/') ? to : '$to/';
      final name = from.split('/').where((s) => s.isNotEmpty).last;
      final ok = await confirmPhoneAction(
        context,
        PhoneActionSpec(
          title: context.l10n.paPushQ(name),
          target: '${widget.phone.label} (${widget.phone.serial})',
          body: context.l10n.paPushBody('$dir$name'),
          irreversible: context.l10n.paPushIrrev,
          goLabel: context.l10n.paSend,
        ),
      );
      if (!ok || !mounted) return;
    }
    await _run((p) => _files.push(from, to, onProgress: p));
  }

  /// Scarica. A local file that already exists is overwritten by adb, so the
  /// panel asks first when there is one; a new name goes straight through.
  Future<void> _pull() async {
    final from = _pullFrom.text.trim();
    final to = _pullTo.text.trim();
    if (isValidPhonePath(from) &&
        isValidLocalPath(to) &&
        File(to).existsSync()) {
      final ok = await confirmPhoneAction(
        context,
        PhoneActionSpec(
          title: context.l10n.paPullQ(to),
          target: '${widget.phone.label} (${widget.phone.serial})',
          body: context.l10n.paPullBody(from),
          irreversible: context.l10n.paPullIrrev,
          goLabel: context.l10n.paOverwrite,
        ),
      );
      if (!ok || !mounted) return;
    }
    await _run((p) => _files.pull(from, to, onProgress: p));
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        Text(context.l10n.paInstallApk, style: _plain),
        TextField(
          key: const ValueKey('phone-file.apk'),
          controller: _apk,
          decoration: InputDecoration(
            hintText: context.l10n.paApkPath,
            isDense: true,
          ),
        ),
        const SizedBox(height: 4),
        FilledButton(
          key: const ValueKey('phone-file.install'),
          onPressed: _busy
              ? null
              : () => _run(
                  (p) => _files.install(_apk.text.trim(), onProgress: p),
                ),
          child: Text(context.l10n.commonInstall),
        ),
        const SizedBox(height: 16),
        Text(context.l10n.paPullTitle, style: _plain),
        TextField(
          key: const ValueKey('phone-file.pull.from'),
          controller: _pullFrom,
          decoration: InputDecoration(
            hintText: context.l10n.paPhonePath,
            isDense: true,
          ),
        ),
        TextField(
          key: const ValueKey('phone-file.pull.to'),
          controller: _pullTo,
          decoration: InputDecoration(
            hintText: context.l10n.paLocalPath,
            isDense: true,
          ),
        ),
        const SizedBox(height: 4),
        FilledButton(
          key: const ValueKey('phone-file.pull'),
          onPressed: _busy ? null : _pull,
          child: Text(context.l10n.paDownload),
        ),
        const SizedBox(height: 16),
        Text(context.l10n.paPushTitle, style: _plain),
        TextField(
          key: const ValueKey('phone-file.push.from'),
          controller: _pushFrom,
          decoration: InputDecoration(
            hintText: context.l10n.paLocalFile,
            isDense: true,
          ),
        ),
        TextField(
          key: const ValueKey('phone-file.push.to'),
          controller: _pushTo,
          decoration: InputDecoration(
            hintText: context.l10n.paPhoneFolder,
            isDense: true,
          ),
        ),
        const SizedBox(height: 4),
        FilledButton(
          key: const ValueKey('phone-file.push'),
          onPressed: _busy ? null : _push,
          child: Text(context.l10n.paSend),
        ),
        if (_message != null) ...[
          const SizedBox(height: 12),
          Text(_message!, style: _muted),
        ],
      ],
    );
  }
}

/// The Info tab: the model, Android version and API level, read with
/// `getprop`. Read-only.
class PhoneInfoTab extends ConsumerStatefulWidget {
  final PhoneDevice phone;

  const PhoneInfoTab({super.key, required this.phone});

  @override
  ConsumerState<PhoneInfoTab> createState() => _PhoneInfoTabState();
}

class _PhoneInfoTabState extends ConsumerState<PhoneInfoTab> {
  late final Future<Map<String, String>> _info;

  @override
  void initState() {
    super.initState();
    _info = PhoneInfo(
      serial: widget.phone.serial,
      run: ref.read(phoneAdbRunProvider),
    ).read();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, String>>(
      future: _info,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator(strokeWidth: 2));
        }
        final values = {
          context.l10n.paSerial: widget.phone.serial,
          ...?snap.data,
        };
        return ListView(
          key: const ValueKey('phone-info.list'),
          children: [
            for (final e in values.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: '${e.key}: ', style: _muted),
                      TextSpan(text: e.value, style: _plain),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The Comandi tab: the actions that change the phone. Each one asks the
/// confirm step first (what it does, what cannot be undone) and sends nothing
/// when the answer is no. Nothing here runs from a timer.
class PhoneCommandsTab extends ConsumerStatefulWidget {
  final PhoneDevice phone;

  const PhoneCommandsTab({super.key, required this.phone});

  @override
  ConsumerState<PhoneCommandsTab> createState() => _PhoneCommandsTabState();
}

class _PhoneCommandsTabState extends ConsumerState<PhoneCommandsTab> {
  final _package = TextEditingController();
  final _key = TextEditingController();
  final _value = TextEditingController();
  final _shell = TextEditingController();
  SettingsNamespace _namespace = SettingsNamespace.global;
  String? _message;

  @override
  void dispose() {
    _package.dispose();
    _key.dispose();
    _value.dispose();
    _shell.dispose();
    super.dispose();
  }

  /// The shell box: the line is split into words without a shell, refused
  /// when it has a command separator, and only then goes to the confirm.
  Future<void> _runShell() async {
    final List<String> words;
    try {
      words = splitShellLine(_shell.text);
    } on PhoneShellRefused catch (e) {
      setState(() => _message = context.l10n.paRefused(e.reason));
      return;
    }
    await _perform(() => PhoneCommand.shell(words));
  }

  /// Builds the command, asks the confirm and runs it. A name or value adb
  /// would not take is refused before anything is sent.
  Future<void> _perform(PhoneCommand Function() build) async {
    final PhoneCommand command;
    try {
      command = build();
    } on ArgumentError {
      setState(() => _message = context.l10n.paInvalid);
      return;
    }
    final destructive = PhoneDestructive(
      serial: widget.phone.serial,
      label: widget.phone.label,
      run: ref.read(phoneAdbRunProvider),
      runShell: ref.read(phoneShellRunProvider),
    );
    final outcome = await destructive.perform(
      command,
      confirm: (spec) => confirmPhoneAction(context, spec),
    );
    if (!mounted) return;
    setState(
      () => _message = switch (outcome.kind) {
        PhoneOutcomeKind.done =>
          outcome.text.isEmpty
              ? context.l10n.paDone
              : context.l10n.paDoneText(outcome.text),
        PhoneOutcomeKind.cancelled => context.l10n.paCancelled,
        PhoneOutcomeKind.failed => context.l10n.paFailedText(outcome.text),
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget action(String key, String label, PhoneCommand Function() build) =>
        OutlinedButton(
          key: ValueKey('phone-cmd.$key'),
          onPressed: () => _perform(build),
          child: Text(label),
        );
    return ListView(
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            action('reboot', context.l10n.paReboot, PhoneCommand.reboot),
            action(
              'recovery',
              context.l10n.paRecovery,
              PhoneCommand.rebootRecovery,
            ),
            action(
              'wifi-off',
              context.l10n.paWifiOff,
              () => PhoneCommand.wifi(on: false),
            ),
            action(
              'wifi-on',
              context.l10n.paWifiOn,
              () => PhoneCommand.wifi(on: true),
            ),
            action(
              'data-off',
              context.l10n.paDataOff,
              () => PhoneCommand.mobileData(on: false),
            ),
            action(
              'data-on',
              context.l10n.paDataOn,
              () => PhoneCommand.mobileData(on: true),
            ),
            action(
              'screen-off',
              context.l10n.paScreenOff,
              () => PhoneCommand.screen(on: false),
            ),
            action(
              'screen-on',
              context.l10n.paScreenOn,
              () => PhoneCommand.screen(on: true),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(context.l10n.paByPackage, style: _plain),
        TextField(
          key: const ValueKey('phone-cmd.package'),
          controller: _package,
          decoration: InputDecoration(
            hintText: context.l10n.paPkgHint,
            isDense: true,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          children: [
            action(
              'uninstall',
              context.l10n.paUninstall,
              () => PhoneCommand.uninstall(_package.text.trim()),
            ),
            action(
              'clear',
              context.l10n.paClearData,
              () => PhoneCommand.clearData(_package.text.trim()),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(context.l10n.paSetting, style: _plain),
        Wrap(
          spacing: 6,
          children: [
            for (final ns in SettingsNamespace.values)
              ChoiceChip(
                key: ValueKey('phone-cmd.ns.${ns.name}'),
                label: Text(ns.name),
                selected: _namespace == ns,
                onSelected: (_) => setState(() => _namespace = ns),
              ),
          ],
        ),
        TextField(
          key: const ValueKey('phone-cmd.setting.key'),
          controller: _key,
          decoration: InputDecoration(
            hintText: context.l10n.paKey,
            isDense: true,
          ),
        ),
        TextField(
          key: const ValueKey('phone-cmd.setting.value'),
          controller: _value,
          decoration: InputDecoration(
            hintText: context.l10n.paValue,
            isDense: true,
          ),
        ),
        const SizedBox(height: 6),
        action(
          'settings',
          context.l10n.paChangeSetting,
          () => PhoneCommand.settingsPut(
            _namespace,
            _key.text.trim(),
            _value.text.trim(),
          ),
        ),
        const SizedBox(height: 16),
        Text(context.l10n.paShell, style: _plain),
        TextField(
          key: const ValueKey('phone-cmd.shell.line'),
          controller: _shell,
          decoration: InputDecoration(
            hintText: context.l10n.paShellHint,
            isDense: true,
          ),
        ),
        const SizedBox(height: 6),
        OutlinedButton(
          key: const ValueKey('phone-cmd.shell.run'),
          onPressed: _runShell,
          child: Text(context.l10n.paRun),
        ),
        if (_message != null) ...[
          const SizedBox(height: 12),
          Text(_message!, style: _muted),
        ],
      ],
    );
  }
}
