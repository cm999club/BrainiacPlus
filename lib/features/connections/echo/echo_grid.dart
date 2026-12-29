import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/echo/echo_models.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import '../../../core/widgets/heading_semantics.dart';
import 'echo_art.dart';
import 'echo_guide.dart';

/// Children of the same width, as many beside each other as fit at [min],
/// each row as tall as its tallest.
class EchoGrid extends StatelessWidget {
  const EchoGrid({
    super.key,
    required this.children,
    this.min = 140,
    this.most = 3,
    this.gap = 12,
  });

  final List<Widget> children;
  final double min;
  final int most;
  final double gap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = MediaQuery.textScalerOf(context).scale(min);
      final n = ((box.maxWidth + gap) / (wide + gap)).floor().clamp(1, most);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i += n) ...[
            if (i > 0) SizedBox(height: gap),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var j = i; j < i + n; j++) ...[
                    if (j > i) SizedBox(width: gap),
                    Expanded(
                      child: j < children.length
                          ? children[j]
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      );
    },
  );
}

/// A plain button that starts where the words above it do.
final echoFlushButton = ButtonStyle(
  padding: const WidgetStatePropertyAll(EdgeInsets.fromLTRB(4, 8, 14, 8)),
);

/// How hard a model is, in a word and a colour: the same in the grid and in
/// its guide.
List<Widget> echoModelPills(AppLocalizations t, EchoModel m) => [
  switch (m.effort) {
    EchoEffort.usb => GlassPill(
      t.echoEffortUsb,
      icon: AppIcons.usb,
      color: GlassInk.done,
    ),
    EchoEffort.solder => GlassPill(
      t.echoEffortSolder,
      icon: AppIcons.zap,
      color: GlassInk.warn,
    ),
  },
  if (!m.tested)
    GlassPill(
      t.echoModelTrial,
      icon: AppIcons.flaskConical,
      color: GlassInk.going,
    ),
];

/// «with clock» is the only part of those names that is a word.
String echoRefusedName(AppLocalizations t, String name) {
  const clock = ' with clock';
  return name.contains(clock)
      ? t.echoWithClock(name.replaceFirst(clock, ''))
      : name;
}

/// «Quale Echo hai?»: the code under the device answers at once, or the
/// person recognises theirs among the pictures.
class EchoCatalog extends ConsumerStatefulWidget {
  const EchoCatalog({super.key, required this.onPick});

  final ValueChanged<EchoModel> onPick;

  @override
  ConsumerState<EchoCatalog> createState() => _EchoCatalogState();
}

class _EchoCatalogState extends ConsumerState<EchoCatalog> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final answer = readEchoCode(_code.text);
    final steps = ref.watch(echoProgressProvider);
    final mine = answer is EchoCodeKnown ? answer.model : null;
    Widget tile(EchoModel m) => _ModelTile(
      key: ValueKey('echo.model.${m.codename}'),
      model: m,
      selected: m == mine,
      done: echoStepsDone(m, steps),
      onTap: () => widget.onPick(m),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _reader(t, answer),
        for (final (title, hint, effort) in [
          (t.echoGroupEasy, t.echoGroupEasyHint, EchoEffort.usb),
          (t.echoGroupHard, t.echoGroupHardHint, EchoEffort.solder),
        ]) ...[
          _group(title, hint),
          EchoGrid(
            children: [
              for (final m in kEchoModels)
                if (m.effort == effort) tile(m),
            ],
          ),
        ],
        _group(t.echoGroupNot, t.echoGroupNotHint),
        EchoGrid(
          children: [
            for (final code in kEchoLookAlikes)
              _RefusedTile(
                key: ValueKey('echo.not.$code'),
                code: code,
                name: echoRefusedName(t, kEchoNotSupported[code]!),
              ),
          ],
        ),
      ],
    );
  }

  Widget _reader(AppLocalizations t, EchoCodeAnswer answer) {
    final field = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(t.echoWhichHint),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: TextField(
            key: const ValueKey('echo.code'),
            controller: _code,
            autocorrect: false,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              isDense: true,
              hintText: t.echoCodeField,
              prefixIcon: const Icon(AppIcons.search, size: 18),
            ),
          ),
        ),
      ],
    );
    final (String, IconData, Color)? said = switch (answer) {
      EchoCodeShort() => null,
      EchoCodeKnown(:final model) => (
        t.echoCodeKnown('${model.name} (${model.year})'),
        AppIcons.checkCircle,
        GlassInk.done,
      ),
      EchoCodeRefused(:final name) => (
        t.echoCodeRefused(echoRefusedName(t, name)),
        AppIcons.xCircle,
        GlassInk.danger,
      ),
      EchoCodeUnknown() => (t.echoCodeUnknown, AppIcons.info, GlassInk.warn),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) => box.maxWidth < 460
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Center(child: EchoCodeArt()),
                    const SizedBox(height: 12),
                    field,
                  ],
                )
              : Row(
                  children: [
                    const EchoCodeArt(),
                    const SizedBox(width: 20),
                    Expanded(child: field),
                  ],
                ),
        ),
        if (said case final said?)
          Semantics(
            liveRegion: true,
            child: GlassNotice(
              key: const ValueKey('echo.code.answer'),
              text: said.$1,
              icon: said.$2,
              color: said.$3,
              margin: const EdgeInsets.only(top: 14),
              action: answer is EchoCodeKnown
                  ? TextButton(
                      key: const ValueKey('echo.code.open'),
                      onPressed: () => widget.onPick(answer.model),
                      child: Text(t.echoOpenModel),
                    )
                  : null,
            ),
          ),
      ],
    );
  }

  Widget _group(String title, String hint) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 24, 2, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HeadingSemantics(
          level: 4,
          child: Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(hint, style: TextStyle(color: GlassInk.soft, fontSize: 12.5)),
      ],
    ),
  );
}

/// The picture on the light it stands in, above its words.
class _Face extends StatelessWidget {
  const _Face({required this.art, required this.children});

  final Widget art;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        height: 112,
        width: double.infinity,
        child: FittedBox(child: art),
      ),
      const SizedBox(height: 10),
      ...children,
    ],
  );
}

class _Names extends StatelessWidget {
  const _Names(this.name, this.line);

  final String name;
  final String line;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w700,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 2),
        Text(line, style: TextStyle(color: GlassInk.soft, fontSize: 12.5)),
      ],
    ),
  );
}

class _ModelTile extends StatelessWidget {
  const _ModelTile({
    super.key,
    required this.model,
    required this.selected,
    required this.done,
    required this.onTap,
  });

  final EchoModel model;
  final bool selected;
  final int done;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final all = echoStepsOf(model).length;
    return GlassTile(
      margin: EdgeInsets.zero,
      padding: const EdgeInsets.fromLTRB(12, 12, 10, 14),
      selected: selected,
      tone: KitTone.done,
      onTap: onTap,
      body: _Face(
        art: EchoArt.of(model),
        children: [
          _Names(model.name, '${model.code} · ${model.year}'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ...echoModelPills(t, model),
              if (done > 0)
                GlassPill(
                  t.echoGuideProgress(done, all),
                  icon: AppIcons.listChecks,
                  color: done == all ? GlassInk.done : null,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RefusedTile extends StatelessWidget {
  const _RefusedTile({super.key, required this.code, required this.name});

  final String code;
  final String name;

  @override
  Widget build(BuildContext context) => GlassTile(
    margin: EdgeInsets.zero,
    padding: const EdgeInsets.fromLTRB(12, 12, 10, 14),
    body: _Face(
      art: const EchoArt(
        shape: EchoShape.fabricPuck,
        codename: 'donut',
        faded: true,
      ),
      children: [
        _Names(name, code),
        GlassPill(
          context.l10n.echoNotYet,
          icon: AppIcons.xCircle,
          color: GlassInk.danger,
        ),
      ],
    ),
  );
}
