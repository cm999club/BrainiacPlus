import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'error_reporter.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// Puts the error banner over the app.
///
/// The banner is the only place several classes of failure ever surface, so
/// it has to be a debugging instrument rather than a notification: every
/// error reachable, the full text copyable, the stack trace one tap away.
class ErrorOverlay extends StatelessWidget {
  final Widget child;

  const ErrorOverlay({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<ErrorEntry>>(
      valueListenable: ErrorReporter.instance.errors,
      builder: (context, errors, _) {
        if (errors.isEmpty) return child;

        return Stack(
          children: [
            child,
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: Align(
                alignment: Alignment.bottomRight,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: ErrorBanner(entries: errors),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The banner itself. Public so it can be exercised in widget tests without
/// standing up the whole app.
class ErrorBanner extends StatefulWidget {
  final List<ErrorEntry> entries;

  const ErrorBanner({super.key, required this.entries});

  @override
  State<ErrorBanner> createState() => _ErrorBannerState();
}

class _ErrorBannerState extends State<ErrorBanner> {
  /// Index counted from the end: 0 is the newest error. Anchoring to the end
  /// keeps the selection meaningful while new errors arrive.
  int _fromEnd = 0;
  bool _expanded = false;

  ErrorEntry get _current =>
      widget.entries[widget.entries.length - 1 - _clampedFromEnd];

  int get _clampedFromEnd => _fromEnd.clamp(0, widget.entries.length - 1);

  void _step(int delta) => setState(() {
    _fromEnd = (_clampedFromEnd + delta).clamp(0, widget.entries.length - 1);
  });

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _current.toReport()));
    if (!mounted) return;
    _toast(context.l10n.eoCopied);
  }

  Future<void> _copyAll() async {
    final all = widget.entries.reversed.map((e) => e.toReport()).join('\n\n');
    await Clipboard.setData(ClipboardData(text: all));
    if (!mounted) return;
    _toast(context.l10n.eoCopiedN(widget.entries.length));
  }

  void _toast(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entry = _current;
    final total = widget.entries.length;
    final position = total - _clampedFromEnd;

    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF2A0E12).withValues(alpha: 0.96),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.redAccent.withValues(alpha: 0.55)),
          boxShadow: const [
            BoxShadow(color: Colors.black54, blurRadius: 18, spreadRadius: -4),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _header(entry, total, position),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              // Deliberatamente Text e non SelectableText: selezionare apre
              // gli handle di selezione, che cercano un Overlay antenato —
              // e qui sopra il Navigator non ce n'è. Il testo si porta via
              // con «Copia», che dà anche stack e contesto.
              child: Text(
                entry.message,
                maxLines: _expanded ? null : 3,
                overflow: _expanded ? null : TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  height: 1.35,
                ),
              ),
            ),
            if (_expanded) _stack(entry),
            _actions(entry),
          ],
        ),
      ),
    );
  }

  Widget _header(ErrorEntry entry, int total, int position) {
    final time = entry.lastSeen.toIso8601String().split('T').last.split('.')[0];

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 8),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: Colors.redAccent, size: 18),
          const SizedBox(width: 8),
          _chip(entry.context),
          if (entry.count > 1) ...[
            const SizedBox(width: 6),
            _chip('×${entry.count}'),
          ],
          const SizedBox(width: 8),
          Text(
            time,
            style: const TextStyle(color: Colors.white54, fontSize: 11),
          ),
          const Spacer(),
          if (total > 1) ...[
            Text(
              '$position/$total',
              style: const TextStyle(color: Colors.white70, fontSize: 11),
            ),
            _iconButton(
              Icons.keyboard_arrow_up,
              context.l10n.eoPrev,
              _clampedFromEnd < total - 1 ? () => _step(1) : null,
            ),
            _iconButton(
              Icons.keyboard_arrow_down,
              context.l10n.eoNext,
              _clampedFromEnd > 0 ? () => _step(-1) : null,
            ),
          ],
          _iconButton(
            Icons.close,
            context.l10n.eoClose,
            () => ErrorReporter.instance.dismiss(entry),
          ),
        ],
      ),
    );
  }

  Widget _stack(ErrorEntry entry) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 220),
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(8),
      ),
      child: SingleChildScrollView(
        child: Text(
          entry.stackTrace?.toString() ?? context.l10n.eoNoStack,
          style: const TextStyle(
            color: Colors.white70,
            fontFamily: 'monospace',
            fontSize: 11,
            height: 1.3,
          ),
        ),
      ),
    );
  }

  Widget _actions(ErrorEntry entry) {
    final logPath = ErrorReporter.instance.logPath;

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Row(
        children: [
          TextButton.icon(
            onPressed: () => setState(() => _expanded = !_expanded),
            icon: Icon(
              _expanded ? Icons.unfold_less : Icons.unfold_more,
              size: 16,
            ),
            label: Text(
              _expanded ? context.l10n.eoCollapse : context.l10n.eoStackTrace,
            ),
            style: _buttonStyle(Colors.white),
          ),
          TextButton.icon(
            onPressed: _copy,
            icon: const Icon(Icons.copy_all, size: 16),
            label: Text(context.l10n.eoCopy),
            style: _buttonStyle(Colors.white),
          ),
          if (widget.entries.length > 1)
            TextButton(
              onPressed: _copyAll,
              style: _buttonStyle(Colors.white70),
              child: Text(context.l10n.eoCopyAll(widget.entries.length)),
            ),
          const Spacer(),
          if (logPath != null)
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: logPath));
                if (mounted) _toast(context.l10n.eoLogCopied);
              },
              icon: const Icon(Icons.description_outlined, size: 16),
              label: const Text('Log'),
              style: _buttonStyle(Colors.white54),
            ),
          TextButton(
            onPressed: ErrorReporter.instance.clear,
            style: _buttonStyle(Colors.white54),
            child: Text(context.l10n.eoDismissAll),
          ),
        ],
      ),
    );
  }

  ButtonStyle _buttonStyle(Color color) => TextButton.styleFrom(
    foregroundColor: color,
    padding: const EdgeInsets.symmetric(horizontal: 10),
    minimumSize: const Size(0, 32),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    textStyle: const TextStyle(fontSize: 12),
  );

  Widget _chip(String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: Colors.redAccent.withValues(alpha: 0.18),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      label,
      style: const TextStyle(
        color: Colors.redAccent,
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
      ),
    ),
  );

  /// Deliberately no `tooltip:`. The overlay is mounted above the Navigator,
  /// so a Tooltip here finds no Overlay ancestor and throws on every frame —
  /// the banner would then be reporting itself. Semantics keeps the label for
  /// screen readers without needing an Overlay.
  Widget _iconButton(IconData icon, String label, VoidCallback? onPressed) =>
      Semantics(
        label: label,
        button: true,
        child: IconButton(
          onPressed: onPressed,
          icon: Icon(icon, size: 18),
          color: Colors.white70,
          disabledColor: Colors.white24,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          padding: EdgeInsets.zero,
        ),
      );
}
