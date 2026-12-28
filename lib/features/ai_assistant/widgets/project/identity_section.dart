import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/brand_hub/brand_font_catalogue.dart';
import '../../../../core/brand_hub/brand_font_roles.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/widgets/glass/glass_kit.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../services/project_identity_service.dart';

/// A block of a Kit settings panel (Identità, Impostazioni): a card with a
/// tinted glyph, the title, one line saying what the block is for, and the
/// content. [trailing] sits at the end of the title row. On a glass ground
/// ([GlassPane]) it is a slab of glass like the others.
class IdentitySection extends StatelessWidget {
  final String title;
  final String? hint;
  final Widget? trailing;

  /// The glyph beside the title; none when null.
  final IconData? icon;
  final Widget child;

  const IdentitySection({
    super.key,
    required this.title,
    this.hint,
    this.trailing,
    this.icon,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (GlassPane.of(context)) {
      return GlassSection(
        title: title,
        icon: icon,
        hint: hint,
        actions: [?trailing],
        child: child,
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: AppColors.glassBgDark,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.glassBorderDark),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (icon != null) ...[
                IdentityIconTile(icon: icon!),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (hint != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(
                          hint!,
                          style: const TextStyle(
                            color: AppColors.textTertiary,
                            fontSize: 11.5,
                            height: 1.35,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

/// The glyph of a block: a small tile in the panel's accent, so the blocks
/// can be told apart at a glance.
class IdentityIconTile extends StatelessWidget {
  final IconData icon;

  const IdentityIconTile({super.key, required this.icon});

  @override
  Widget build(BuildContext context) => Container(
    width: 26,
    height: 26,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: HudTheme.violet.withValues(alpha: 0.22),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Icon(icon, size: 14, color: HudTheme.violetSoft),
  );
}

/// The save state of a Kit panel, as a chip beside its title: «Da salvare»
/// while the form holds what the file does not, «Nel file» when it holds
/// what the file says.
class IdentitySaveChip extends StatelessWidget {
  final bool unsaved;

  const IdentitySaveChip({super.key, required this.unsaved});

  @override
  Widget build(BuildContext context) {
    final color = unsaved ? HudTheme.amber : HudTheme.ok;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            unsaved ? AppIcons.edit : AppIcons.checkCircle,
            size: 12,
            color: color,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              unsaved ? context.l10n.idToSave : context.l10n.idInFile,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The bar under a Kit panel's body, set off from the form above it: the
/// save line and its buttons ([ProjectPanelSaveBar]) on a surface of their
/// own.
class IdentityFooter extends StatelessWidget {
  final Widget child;

  const IdentityFooter({super.key, required this.child});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: AppColors.glassBgDark,
      border: Border(top: BorderSide(color: AppColors.glassBorderDark)),
    ),
    child: child,
  );
}

/// The look of the Identità panel's text fields.
InputDecoration identityInputDecoration({
  String? label,
  String? hint,
  String? error,
}) => InputDecoration(
  labelText: label,
  hintText: hint,
  errorText: error,
  // On glass the theme's own borders win over this one.
  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
);

/// A one-line notice above the form («identity.json illeggibile»).
class IdentityNotice extends StatelessWidget {
  final String text;

  const IdentityNotice({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    const color = AppColors.systemOrange;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(AppIcons.warning, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 12))),
        ],
      ),
    );
  }
}

/// «Applica al progetto ▸»: writes the identity into the project. It sits
/// beside «Salva» in the panel's save bar.
class IdentityApplyButton extends StatelessWidget {
  final bool enabled;

  /// An apply is under way (planning, review, writing): the button shows an
  /// hourglass and does not react.
  final bool applying;
  final VoidCallback onApply;

  const IdentityApplyButton({
    super.key,
    required this.enabled,
    required this.applying,
    required this.onApply,
  });

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      key: const Key('identity-apply'),
      onPressed: enabled && !applying ? onApply : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (applying) ...[
            // A still icon, not a spinner: the review dialog is open over
            // this button for most of the wait.
            Icon(
              AppIcons.hourglass,
              key: const Key('identity-applying'),
              size: 14,
            ),
            const SizedBox(width: 8),
          ],
          Text(context.l10n.idApply),
        ],
      ),
    );
  }
}

/// A font family as the identity stores it: trimmed, null when blank.
String? identityFamilyOf(String text) =>
    text.trim().isEmpty ? null : text.trim();

final ProjectIdentity _fontProbe = ProjectIdentity.defaults(
  name: 'x',
  primary: BrandColor('#000000'),
);

/// Whether the identity file would accept [family] (null is fine): it ends
/// up quoted in generated code, so not every character goes. Asks the model
/// itself rather than repeating its rule.
bool identityFontOk(String? family) =>
    family == null ||
    ProjectIdentity.tryFromJson(
          _fontProbe.copyWith(fonts: IdentityFonts(display: family)).toJson(),
        ) !=
        null;

/// The «Font» block: three family names. [onChanged] is called after any
/// of them was edited; the panel reads the controllers.
class IdentityFontsSection extends StatelessWidget {
  final TextEditingController display;
  final TextEditingController body;
  final TextEditingController mono;
  final VoidCallback onChanged;

  const IdentityFontsSection({
    super.key,
    required this.display,
    required this.body,
    required this.mono,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return IdentitySection(
      title: context.l10n.idFont,
      icon: AppIcons.languages,
      hint: context.l10n.idFontHint,
      child: Column(
        children: [
          for (final (i, role) in FontRole.values.indexed) ...[
            if (i > 0) const SizedBox(height: 10),
            IdentityFontField(
              role: role,
              controller: switch (role) {
                FontRole.display => display,
                FontRole.body => body,
                FontRole.mono => mono,
              },
              onChanged: onChanged,
            ),
          ],
        ],
      ),
    );
  }
}

/// The family of one role of the text. While a name is being typed it offers
/// the known ones that start like it ([BrandFontCatalogue]); any other name
/// goes too.
class IdentityFontField extends StatefulWidget {
  final FontRole role;
  final TextEditingController controller;
  final VoidCallback onChanged;

  const IdentityFontField({
    super.key,
    required this.role,
    required this.controller,
    required this.onChanged,
  });

  @override
  State<IdentityFontField> createState() => _IdentityFontFieldState();
}

class _IdentityFontFieldState extends State<IdentityFontField> {
  final FocusNode _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => RawAutocomplete<String>(
      textEditingController: widget.controller,
      focusNode: _focus,
      optionsBuilder: (value) =>
          BrandFontCatalogue.suggest(widget.role, value.text),
      onSelected: (_) => widget.onChanged(),
      optionsViewBuilder: (context, choose, options) => Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Material(
            elevation: 10,
            color: HudTheme.panel,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: box.maxWidth,
                maxHeight: 264,
              ),
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 4),
                shrinkWrap: true,
                children: [
                  for (final (i, family) in options.indexed)
                    ListTile(
                      key: ValueKey('font-option-$family'),
                      minTileHeight: 44,
                      // The one Enter would take.
                      tileColor: AutocompleteHighlightedOption.of(context) == i
                          ? Colors.white.withValues(alpha: 0.1)
                          : null,
                      title: Text(
                        family,
                        style: TextStyle(fontFamily: family, fontSize: 15),
                      ),
                      onTap: () => choose(family),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      fieldViewBuilder: (context, controller, focus, submit) => TextField(
        key: Key('identity-font-${widget.role.name}'),
        controller: controller,
        focusNode: focus,
        maxLength: 60,
        buildCounter:
            (_, {required currentLength, required isFocused, maxLength}) =>
                null,
        onChanged: (_) => widget.onChanged(),
        onSubmitted: (_) => submit(),
        decoration: identityInputDecoration(
          label: switch (widget.role) {
            FontRole.display => context.l10n.idFontHeadings,
            FontRole.body => context.l10n.idFontBody,
            FontRole.mono => context.l10n.idFontCode,
          },
          hint: context.l10n.idFontFamilyHint,
          error: identityFontOk(identityFamilyOf(controller.text))
              ? null
              : context.l10n.idBadName,
        ),
      ),
    ),
  );
}
