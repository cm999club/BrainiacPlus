/// «Motore AI» of a project (spec 2026-11-20-cloud-engine-keys, §6.10):
/// the app's local engine, or a cloud engine with an API key from the
/// project's `.env`. Turning the cloud on needs «Ho capito» under what
/// leaves the machine; the choice goes to `~/.brainiac/cloud_engines.json`,
/// written only from here. The key can be pasted here too (spec
/// 2026-11-23-engine-panel-api-key): «Salva» writes it into the project's
/// `.env` with the protections of «Variabili d'ambiente», and a saved key is
/// never shown.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/services/cloud/cloud_bridge_adapter.dart';
import '../../../../core/services/cloud/cloud_engine_store.dart';
import '../../../../core/services/cloud/cloud_errors.dart' show formatUsd;
import '../../../../core/services/cloud/cloud_prices.dart';
import '../../../../core/services/cloud/cloud_provider.dart';
import '../../../../core/services/cloud/project_env_file.dart';
import '../../../../core/services/cloud/project_env_store.dart';
import '../../../../core/services/service_logo.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/widgets/service_mark.dart';
import '../../../settings/providers/cloud_engine_providers.dart';
import 'env_git_ops.dart';
import 'env_untrack_prompt.dart';
import 'env_vault_ops.dart';
import 'panel_chrome.dart';
import 'project_env_panel.dart' show keyCheckLabel;
import 'settings_fields.dart';
import 'unsaved_edits.dart';

const String _whatLeaves =
    'Cosa esce dalla macchina: il prompt di sistema e il contesto del '
    'progetto, i messaggi della chat, i file che gli agenti leggono, '
    "l'output dei comandi, i risultati degli strumenti MCP e le immagini. ";

/// What leaves the machine when Anthropic is on (the person reads it before
/// turning it on).
const String kCloudDisclosure =
    '${_whatLeaves}Anthropic cancella input e output entro 30 giorni e non li usa per '
    "l'addestramento; i contenuti segnalati dai suoi controlli di sicurezza "
    'possono restare fino a 2 anni.';

/// What leaves the machine with each service, and what the service does
/// with it, from its own terms (read 2026-11-21: developers.openai.com
/// «your data», aistudio.google.com terms, openrouter.ai FAQ and privacy;
/// dev.meta.ai pricing page, read 2026-12-12).
String cloudDisclosure(CloudProviderId id, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return t.cloudWhatLeaves +
      switch (id) {
        CloudProviderId.anthropic => t.cloudDiscAnthropic,
        CloudProviderId.openai => t.cloudDiscOpenai,
        CloudProviderId.gemini => t.cloudDiscGemini,
        CloudProviderId.openrouter => t.cloudDiscOpenrouter,
        CloudProviderId.meta => t.cloudDiscMeta,
      };
}

/// The real cap is the Console's.
const String kConsoleAdvice =
    'Consiglio: crea nella Console un workspace per questo progetto, con '
    'una chiave sua e un limite di spesa. È il blocco vero, lato server.';

/// Where each service stops the spend on its side.
String cloudSpendAdvice(CloudProviderId id, [AppLocalizations? l10n]) {
  final t = l10n ?? italianL10n;
  return switch (id) {
    CloudProviderId.anthropic => t.cloudAdviceAnthropic,
    CloudProviderId.openai => t.cloudAdviceOpenai,
    CloudProviderId.gemini => t.cloudAdviceGemini,
    CloudProviderId.openrouter => t.cloudAdviceOpenrouter,
    CloudProviderId.meta => t.cloudAdviceMeta,
  };
}

String _num(double v) => v == v.roundToDouble()
    ? v.toStringAsFixed(0)
    : v.toStringAsFixed(2).replaceAll('.', ',');

/// A model of the menu with its price: `Claude Opus 5.5 · 4/20 $ per milione`.
String modelMenuLabel(
  CloudModel m, {
  CloudProvider provider = CloudProviders.anthropic,
  AppLocalizations? l10n,
}) {
  final price = CloudPriceTable.priceOf(provider.id, m.id);
  if (price == null) return m.label;
  return (l10n ?? italianL10n).engineModelPrice(
    m.label,
    _num(price.inPerM),
    _num(price.outPerM),
  );
}

String _thousands(int n) {
  final s = n.toString();
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(' ');
    out.write(s[i]);
  }
  return out.toString();
}

double? _parseUsd(String text) {
  final v = double.tryParse(text.trim().replaceAll(',', '.'));
  return v == null || v <= 0 ? null : v;
}

class ProjectEnginePanel extends ConsumerStatefulWidget {
  const ProjectEnginePanel({
    super.key,
    required this.projectPath,
    this.dirty,
    this.onSaved,
    this.onOpenEnv,
    this.verify,
    this.gitOps = const ProcessEnvGitOps(),
    this.openUrl,
    this.vaultOps,
  });

  final String projectPath;
  final ValueNotifier<bool>? dirty;
  final VoidCallback? onSaved;

  /// Opens the project's «Variabili d'ambiente».
  final VoidCallback? onOpenEnv;

  final Future<KeyCheck> Function(CloudProvider provider, String key)? verify;

  /// What git says of the project's `.env`, and what it is asked to do.
  final EnvGitOps gitOps;

  /// Opens a page in the browser (the service's keys page); null: the
  /// system's.
  final Future<void> Function(Uri url)? openUrl;

  /// The encrypted copy of the `.env`, refreshed after a saved key when the
  /// project has one (spec 2026-11-23-env-github, §6.6); null is the real
  /// `age`.
  final EnvVaultOps? vaultOps;

  @override
  ConsumerState<ProjectEnginePanel> createState() => _ProjectEnginePanelState();
}

class _ProjectEnginePanelState extends ConsumerState<ProjectEnginePanel>
    with ReportsUnsavedEdits<ProjectEnginePanel> {
  @override
  ValueNotifier<bool>? get unsavedEditsNotifier => widget.dirty;

  late CloudProviderId _providerId;
  CloudProvider get _provider => CloudProviders.byId(_providerId);

  ProjectCloudEngine? _saved;
  late bool _cloud;
  late String _model;
  late final TextEditingController _cap;
  late int _contextChars;
  late bool _fallback;
  bool _understood = false;
  bool _justSaved = false;
  bool _saveFailed = false;
  String? _message;

  /// The last «Verifica»: the service and the key it checked, and what it
  /// said. Shown only while the field (or, when it is empty, the `.env`)
  /// holds that key for that service: a result that comes back after the
  /// key or the service changed, or for a key that left the `.env`, says
  /// nothing (security review of 2026-11-23, F10, R4, R5).
  ({CloudProviderId provider, String key, KeyCheck result})? _checked;

  /// What the encrypted copy's refresh after the last saved key could not
  /// do; null when it went, or when there is no copy.
  String? _vaultNotice;

  /// The key being pasted: only in this field until «Salva» writes it to
  /// the `.env`. A saved key never comes back here: the field gets a new
  /// controller, so even its undo history forgets it ([_resetKey]).
  late TextEditingController _key = TextEditingController()
    ..addListener(_edited);
  bool _showKey = false;
  bool _envTracked = false;

  /// The repository holds a `.env.tmp` an older version left: it may hold
  /// keys (security review of 2026-11-23, R3).
  bool _leftoverTracked = false;

  /// While «Salva» writes: the form does not change under it.
  bool _saving = false;

  /// Empties the key field for good: a new controller (Ctrl+Z on the old
  /// one would bring the key back), masked again.
  void _resetKey() {
    final old = _key..removeListener(_edited);
    _key = TextEditingController()..addListener(_edited);
    _showKey = false;
    // The field lets go of the old controller at the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  String get _typedKey => _key.text.trim();

  ProjectCloudEngine? _read() => ref.read(
    cloudEnginesProvider,
  )[CloudEngineStore.keyFor(widget.projectPath)];

  void _loadFrom(ProjectCloudEngine? saved) {
    _saved = saved;
    _cloud = saved != null;
    _providerId = saved?.provider ?? CloudProviderId.anthropic;
    _model = saved?.model ?? _provider.defaultModel;
    _contextChars = saved?.contextChars ?? kCloudDefaultContextChars;
    _fallback = saved?.refusalFallback ?? true;
  }

  @override
  void initState() {
    super.initState();
    final saved = _read();
    _loadFrom(saved);
    _cap = TextEditingController(
      text: _num(saved?.capUsd ?? kCloudDefaultCapUsd),
    )..addListener(_edited);
    _refreshTracked();
  }

  @override
  void dispose() {
    _cap.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _refreshTracked() async {
    final dir = widget.projectPath;
    final repo = await widget.gitOps.isRepo(dir);
    final tracked = repo && await widget.gitOps.isTracked(dir);
    final leftover = repo && await widget.gitOps.isLeftoverTracked(dir);
    if (mounted) {
      setState(() {
        _envTracked = tracked;
        _leftoverTracked = leftover;
      });
    }
  }

  Future<void> _untrack() async {
    if (!await confirmUntrackEnv(context)) return;
    await widget.gitOps.untrack(widget.projectPath);
    if (mounted) setState(() => _message = null);
    await _refreshTracked();
  }

  Future<void> _untrackLeftover() async {
    if (!await confirmUntrackEnv(context, name: kOldEnvTempName)) return;
    await widget.gitOps.untrackLeftover(widget.projectPath);
    await _refreshTracked();
  }

  Future<void> _openKeys() async {
    final open = widget.openUrl ?? _launch;
    try {
      await open(Uri.parse(_provider.keysUrl));
    } catch (_) {
      // No browser: the link is written on the page anyway.
    }
  }

  static Future<void> _launch(Uri url) async {
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }

  void _edited() {
    setState(() {
      _justSaved = false;
      _message = null;
    });
    reportUnsavedEdits(hasUnsavedEdits);
  }

  @override
  bool get hasUnsavedEdits {
    final saved = _saved;
    if (_cloud != (saved != null)) return true;
    // A pasted key is an edit until «Salva» writes it.
    if (_cloud && _typedKey.isNotEmpty) return true;
    if (saved == null) return false;
    return _providerId != saved.provider ||
        _model != saved.model ||
        _parseUsd(_cap.text) != saved.capUsd ||
        _contextChars != saved.contextChars ||
        _fallback != saved.refusalFallback;
  }

  void _set(VoidCallback change) {
    change();
    _edited();
  }

  Future<void> _save() async {
    if (_saving) return;
    final notifier = ref.read(cloudEnginesProvider.notifier);
    if (!_cloud) {
      if (!notifier.set(widget.projectPath, null)) {
        setState(() => _saveFailed = true);
        return;
      }
      _done(null);
      return;
    }
    final saved = _saved;
    // A new service is a new recipient of the data: read and accept again.
    final switched = saved != null && saved.provider != _providerId;
    if ((saved == null || switched) && !_understood) {
      setState(
        () => _message = saved == null
            ? context.l10n.engineUnderstandToTurnOn
            : context.l10n.engineUnderstandToSwitch,
      );
      return;
    }
    final cap = _parseUsd(_cap.text);
    if (cap == null) {
      setState(() => _message = context.l10n.engineCapInvalid);
      return;
    }
    // Every check first, then the writes: the key never goes in alone. What
    // is saved is taken now, before any wait: the form is inert meanwhile.
    final typed = _typedKey;
    final providerId = _providerId;
    final envVar = _provider.envVar;
    final model = _model;
    final contextChars = _contextChars;
    final fallback = _fallback;
    if (typed.isNotEmpty) {
      if (!isSendableKey(typed)) {
        setState(() => _message = context.l10n.engineBadKey);
        return;
      }
      setState(() => _saving = true);
      final bool written;
      try {
        written = await _writeKey(typed, envVar);
      } finally {
        if (mounted) setState(() => _saving = false);
      }
      if (!written || !mounted) return;
    }
    final engine = saved == null
        ? ProjectCloudEngine(
            provider: providerId,
            model: model,
            capUsd: cap,
            contextChars: contextChars,
            refusalFallback: fallback,
            acceptedAt: ref.read(cloudClockProvider)(),
          )
        : saved.copyWith(
            provider: providerId,
            model: model,
            capUsd: cap,
            contextChars: contextChars,
            refusalFallback: fallback,
            acceptedAt: switched ? ref.read(cloudClockProvider)() : null,
          );
    if (!notifier.set(widget.projectPath, engine)) {
      setState(() => _saveFailed = true);
      return;
    }
    _done(engine);
  }

  void _done(ProjectCloudEngine? engine) {
    setState(() {
      _loadFrom(engine);
      _justSaved = true;
      _saveFailed = false;
      _message = null;
      _understood = false;
    });
    reportUnsavedEdits(false);
    widget.onSaved?.call();
  }

  /// [typed] into the project's `.env` under [envVar], as «Variabili
  /// d'ambiente» writes it: private file, never a `.env` git tracks (the
  /// key would end up in the commits), never a `.env` that cannot be read
  /// (its lines would be lost). In a repository `.env` goes into the
  /// `.gitignore` first, and the key only once git ignores it. False, with
  /// the reason on the panel, when it did not go.
  Future<bool> _writeKey(String typed, String envVar) async {
    final dir = widget.projectPath;
    final l10n = context.l10n;
    void refuse(String why) {
      if (mounted) setState(() => _message = why);
    }

    ProjectEnvFile? readable() {
      try {
        return readProjectEnvForWrite(dir);
      } on ProjectEnvIsLink catch (e) {
        refuse(l10n.engineEnvIsLink(e.target));
        return null;
      } on ProjectEnvUnreadable {
        refuse(l10n.engineEnvUnreadable);
        return null;
      }
    }

    // Readable and with one name first: a save refused for these touches
    // nothing, not even the .gitignore.
    if (readable() == null) return false;
    try {
      await refuseHardLinkedEnv(dir);
    } on ProjectEnvIsHardLink {
      refuse(l10n.engineEnvHardLink);
      return false;
    }
    final repo = await widget.gitOps.isRepo(dir);
    if (repo && await widget.gitOps.isTracked(dir)) {
      if (mounted) setState(() => _envTracked = true);
      refuse(l10n.engineEnvTrackedFirst);
      return false;
    }
    if (repo && !await widget.gitOps.isIgnored(dir)) {
      try {
        await widget.gitOps.ignore(dir);
      } on GitignoreIsLink catch (e) {
        refuse(l10n.engineGitignoreLink(e.target));
        return false;
      } catch (_) {
        refuse(l10n.engineGitignoreFailed);
        return false;
      }
      if (!await widget.gitOps.isIgnored(dir)) {
        refuse(l10n.engineGitignoreFailed);
        return false;
      }
    }
    // Read again once git has answered: a line an agent or «Variabili
    // d'ambiente» wrote meanwhile stays.
    final current = readable();
    if (current == null) return false;
    try {
      await writeProjectEnv(dir, current.withValue(envVar, typed));
    } catch (_) {
      refuse(l10n.engineEnvWriteFailed);
      return false;
    }
    // The copy follows the .env, when there is one; what it could not do
    // is said here too (post-merge review F7).
    unawaited(
      (widget.vaultOps ?? ProcessEnvVaultOps())
          .refresh(dir, onlyExisting: true)
          .then((r) {
            if (mounted) {
              setState(() => _vaultNotice = vaultRefreshNotice(r, dir, l10n));
            }
          }, onError: (_) {}),
    );
    if (mounted) {
      setState(() {
        _resetKey();
        _checked = null;
      });
    }
    return true;
  }

  Future<void> _verifyKey(String key) async {
    final provider = _provider;
    final check = widget.verify ?? verifyCloudKey;
    final result = await check(provider, key);
    if (mounted) {
      setState(
        () => _checked = (provider: provider.id, key: key, result: result),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final dirty = hasUnsavedEdits;
    final model = _provider.model(_model) ?? _provider.models.first;
    return ProjectPanelSaveShortcut(
      enabled: dirty,
      onSave: _save,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ProjectPanelHeader(
            icon: AppIcons.brain,
            title: context.l10n.engineTitle,
            hint: context.l10n.engineHint,
          ),
          Expanded(
            child: AbsorbPointer(
              absorbing: _saving,
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        key: const ValueKey('engine-local'),
                        label: Text(context.l10n.engineLocal),
                        selected: !_cloud,
                        onSelected: (_) => _set(() {
                          _cloud = false;
                          _resetKey();
                        }),
                      ),
                      ChoiceChip(
                        key: const ValueKey('engine-cloud'),
                        label: Text(context.l10n.engineCloud),
                        selected: _cloud,
                        onSelected: (_) => _set(() => _cloud = true),
                      ),
                    ],
                  ),
                  if (_cloud) ..._cloudFields(model),
                  if (_message != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _message!,
                        style: const TextStyle(
                          color: Colors.amber,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
          ProjectPanelSaveBar(
            dirty: dirty,
            justSaved: _justSaved,
            failedFile: _saveFailed ? 'cloud_engines.json' : null,
            onSave: _save,
          ),
        ],
      ),
    );
  }

  List<Widget> _cloudFields(CloudModel model) {
    final key = ProjectKeyReader(widget.projectPath).keyFor(_provider.envVar);
    final spent = ref.watch(projectMonthSpendProvider(widget.projectPath));
    final cap = _parseUsd(_cap.text) ?? kCloudDefaultCapUsd;
    final writePrice =
        CloudPriceTable.priceOf(_provider.id, model.id)?.cacheWritePerM ?? 0;
    final missEstimate = _contextChars / 4 * writePrice / 1e6;
    final typed = _typedKey;
    final sendable = typed.isEmpty || isSendableKey(typed);
    // «Verifica» tries the pasted key first, then the saved one.
    final candidate = typed.isNotEmpty ? typed : key;
    final checked = _checked;
    final shownCheck =
        checked != null &&
            checked.provider == _providerId &&
            checked.key == candidate
        ? checked.result
        : null;
    const small = TextStyle(fontSize: 12);
    return [
      const SizedBox(height: 12),
      DropdownButton<CloudProviderId>(
        key: const ValueKey('engine-provider'),
        isExpanded: true,
        value: _providerId,
        items: [
          for (final p in CloudProviders.all)
            DropdownMenuItem(
              value: p.id,
              child: Row(
                children: [
                  if (cloudServiceLogo(p.id) case final logo?) ...[
                    ServiceMark(logos: [logo], size: 16),
                    const SizedBox(width: 8),
                  ],
                  Text(p.label, style: const TextStyle(fontSize: 13)),
                ],
              ),
            ),
        ],
        onChanged: (id) {
          if (id == null || id == _providerId) return;
          _set(() {
            _providerId = id;
            _model = CloudProviders.byId(id).defaultModel;
            _checked = null;
            // A key belongs to its service: it never goes under another
            // service's name. «Ho capito» belongs to what was read for it.
            _resetKey();
            _understood = false;
          });
        },
      ),
      DropdownButton<String>(
        key: const ValueKey('engine-model'),
        isExpanded: true,
        value: model.id,
        items: [
          for (final m in _provider.models)
            DropdownMenuItem(
              value: m.id,
              child: Text(
                modelMenuLabel(m, provider: _provider, l10n: context.l10n),
                style: small,
              ),
            ),
        ],
        onChanged: (id) {
          if (id != null) _set(() => _model = id);
        },
      ),
      const SizedBox(height: 8),
      Text(context.l10n.engineApiKey(_provider.envVar), style: small),
      TextField(
        key: const ValueKey('engine-key'),
        controller: _key,
        obscureText: !_showKey,
        // The keyboard must not learn it.
        autocorrect: false,
        enableSuggestions: false,
        keyboardType: TextInputType.visiblePassword,
        style: small,
        decoration: InputDecoration(
          isDense: true,
          hintText: key == null
              ? context.l10n.enginePasteKey(_provider.label)
              : context.l10n.engineKeySaved,
          suffixIcon: IconButton(
            key: const ValueKey('engine-key-show'),
            tooltip: _showKey
                ? context.l10n.commonHide
                : context.l10n.commonShow,
            icon: Icon(
              _showKey ? AppIcons.visibilityOff : AppIcons.visibilityOn,
              size: 16,
            ),
            onPressed: () => setState(() => _showKey = !_showKey),
          ),
        ),
      ),
      if (typed.isNotEmpty && !sendable)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            context.l10n.engineBadKey,
            style: TextStyle(color: Colors.redAccent, fontSize: 12),
          ),
        ),
      if (_envTracked)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            children: [
              const Icon(AppIcons.warning, size: 16, color: Colors.redAccent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.engineEnvInRepo,
                  style: TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ),
              TextButton(
                key: const ValueKey('engine-untrack'),
                onPressed: _untrack,
                child: Text(context.l10n.engineStopTracking),
              ),
            ],
          ),
        ),
      if (_leftoverTracked)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            children: [
              const Icon(AppIcons.warning, size: 16, color: Colors.redAccent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.envLeftover,
                  style: TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ),
              TextButton(
                key: const ValueKey('engine-untrack-leftover'),
                onPressed: _untrackLeftover,
                child: Text(context.l10n.engineStopTracking),
              ),
            ],
          ),
        ),
      const SizedBox(height: 4),
      Text(
        context.l10n.engineKeyInEnv(
          _provider.envVar,
          key == null
              ? context.l10n.engineKeyMissing
              : context.l10n.engineKeyFound,
        ),
        style: small,
      ),
      if (_vaultNotice case final notice?)
        Text(
          notice,
          key: const ValueKey('engine-vault-notice'),
          style: const TextStyle(color: Colors.amber, fontSize: 12),
        ),
      Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (shownCheck != null)
            Text(keyCheckLabel(shownCheck, context.l10n), style: small),
          if (candidate != null)
            TextButton(
              key: const ValueKey('engine-verify'),
              onPressed: sendable ? () => _verifyKey(candidate) : null,
              child: Text(context.l10n.engineVerify),
            ),
          TextButton(
            key: const ValueKey('engine-key-link'),
            onPressed: _openKeys,
            child: Text(context.l10n.engineCreateKey),
          ),
          TextButton(
            onPressed: widget.onOpenEnv,
            child: Text(context.l10n.engineOpenEnv),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Text(context.l10n.engineMonthlyCap, style: small),
          const SizedBox(width: 12),
          SizedBox(
            width: 90,
            child: TextField(
              key: const ValueKey('engine-cap'),
              controller: _cap,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: small,
            ),
          ),
        ],
      ),
      const SizedBox(height: 6),
      Text(
        context.l10n.engineSpentThisMonth(formatUsd(spent), formatUsd(cap)),
        style: small,
      ),
      const SizedBox(height: 4),
      LinearProgressIndicator(value: (spent / cap).clamp(0.0, 1.0)),
      const SizedBox(height: 12),
      Text(
        context.l10n.engineCharsPerCall(_thousands(_contextChars)),
        style: small,
      ),
      Slider(
        key: const ValueKey('engine-context'),
        min: 8000,
        max: 400000,
        divisions: 392,
        value: _contextChars.toDouble(),
        onChanged: (v) => _set(() => _contextChars = (v / 1000).round() * 1000),
      ),
      Text(
        context.l10n.engineMissEstimate(formatUsd(missEstimate), model.label),
        style: const TextStyle(fontSize: 11, color: Color(0xAAFFFFFF)),
      ),
      const SizedBox(height: 12),
      if (_providerId != CloudProviderId.anthropic)
        const SizedBox.shrink()
      else if (model.refusalFallback)
        SettingsSwitchRow(
          switchKey: const ValueKey('engine-fallback'),
          title: context.l10n.engineFallbackTitle,
          hint: context.l10n.engineFallbackHint,
          value: _fallback,
          onChanged: (v) => _set(() => _fallback = v),
        )
      else
        Text(
          context.l10n.engineNoFallback(
            model.label.replaceFirst('Claude ', ''),
          ),
          style: small,
        ),
      const SizedBox(height: 12),
      Text(cloudDisclosure(_providerId, context.l10n), style: small),
      if (_saved == null || _saved!.provider != _providerId)
        CheckboxListTile(
          key: const ValueKey('engine-understood'),
          contentPadding: EdgeInsets.zero,
          value: _understood,
          onChanged: (v) => setState(() {
            _understood = v ?? false;
            _message = null;
          }),
          title: Text(context.l10n.engineUnderstood, style: small),
        ),
      const SizedBox(height: 8),
      Text(
        cloudSpendAdvice(_providerId, context.l10n),
        style: const TextStyle(fontSize: 11, color: Color(0xAAFFFFFF)),
      ),
    ];
  }
}

/// The rail's row of a project with a cloud engine: its service, its model
/// and this month's spend against the cap. Shown only while the cloud is
/// on; a tap opens «Motore AI».
class ProjectEngineRailCard extends ConsumerWidget {
  const ProjectEngineRailCard({
    super.key,
    required this.projectPath,
    required this.onOpen,
  });

  final String projectPath;
  final VoidCallback onOpen;

  static const double height = 36;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final engine = ref.watch(projectCloudEngineProvider(projectPath));
    if (engine == null) return const SizedBox.shrink();
    final spent = ref.watch(projectMonthSpendProvider(projectPath));
    return SizedBox(
      height: height,
      child: InkWell(
        onTap: onOpen,
        child: Row(
          children: [
            if (cloudServiceLogo(engine.provider) case final logo?) ...[
              ServiceMark(logos: [logo], size: 14),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                engine.model,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12),
              ),
            ),
            Text(
              '${formatUsd(spent)} / ${formatUsd(engine.capUsd)} \$',
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
