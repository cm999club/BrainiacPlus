import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_language.dart';
import '../../../core/l10n/l10n.dart';
import 'control_center_panel.dart';
import 'control_center_wire.dart';

/// The root of the control center's window (see [ControlCenterWire]): it
/// listens to the app on its channel and gives the panel what arrives.
///
/// The window is never destroyed, only hidden: on `closed` the panel is
/// taken down — nothing animates behind a hidden window — and `shown`
/// brings it back with the last pulse, replaced within a second by a new
/// one.
class ControlCenterApp extends StatefulWidget {
  final MethodChannel channel;

  const ControlCenterApp({
    super.key,
    this.channel = const MethodChannel(ControlCenterWire.channel),
  });

  @override
  State<ControlCenterApp> createState() => _ControlCenterAppState();
}

class _ControlCenterAppState extends State<ControlCenterApp> {
  ControlPulse? _pulse;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    widget.channel.setMethodCallHandler(_handle);
  }

  @override
  void dispose() {
    widget.channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _handle(MethodCall call) async {
    if (!mounted) return;
    switch (call.method) {
      case ControlCenterWire.pulse:
        setState(() => _pulse = ControlPulse.fromJson(call.arguments));
      case ControlCenterWire.closed:
        setState(() => _visible = false);
      case ControlCenterWire.shown:
        setState(() => _visible = true);
    }
  }

  void _invoke(String method, [Object? arguments]) {
    // Nobody to tell when the runner is gone: the window goes with it.
    widget.channel.invokeMethod<void>(method, arguments).catchError((_) {});
  }

  void _action(String name, [Map<String, Object?> args = const {}]) =>
      _invoke(ControlCenterWire.action, {'name': name, ...args});

  @override
  Widget build(BuildContext context) {
    final language = _pulse?.language;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'BrainiacPlus',
      // The window is transparent around the card.
      color: Colors.transparent,
      theme: ThemeData.dark(
        useMaterial3: true,
      ).copyWith(scaffoldBackgroundColor: Colors.transparent),
      locale: language == null ? null : Locale(language),
      supportedLocales: AppLanguage.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      localeListResolutionCallback: (systemLocales, _) =>
          resolveSystemLocale(systemLocales),
      home: !_visible
          ? const SizedBox.shrink()
          : CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    _invoke(ControlCenterWire.hide),
              },
              child: Focus(
                autofocus: true,
                child: ControlCenterPanel(
                  pulse: _pulse,
                  onClose: () => _invoke(ControlCenterWire.hide),
                  onOpenApp: () => _invoke(ControlCenterWire.showMain),
                  onOpenRoute: (route) {
                    _action(ControlAction.openRoute, {'route': route});
                    _invoke(ControlCenterWire.showMain);
                  },
                  onOpenProject: (path) {
                    _action(ControlAction.openProject, {'path': path});
                    _invoke(ControlCenterWire.showMain);
                  },
                  onCancelTask: (id) =>
                      _action(ControlAction.cancelTask, {'id': id}),
                  onQuit: () => _action(ControlAction.quit),
                ),
              ),
            ),
    );
  }
}
