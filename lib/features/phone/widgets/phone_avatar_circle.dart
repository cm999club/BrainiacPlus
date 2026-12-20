import 'dart:typed_data';

import '../projects/phone_session_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../phone_session_client.dart';
import '../projects/phone_session_providers.dart';

/// Il logo PNG di un progetto, dalla miniatura del PC (`project.logo`). Null se
/// il PC non ne ha o non riesce a mandarlo: l'avatar mostra l'iniziale.
final phoneProjectLogoProvider = FutureProvider.autoDispose
    .family<Uint8List?, String>((ref, projectPath) async {
      try {
        final result = await ref.read(phoneSessionClientProvider).call(
          'project.logo',
          {'project': projectPath},
        );
        return phoneLogoBytes(result);
      } on PhoneApiException {
        return null;
      } on FormatException {
        return null;
      }
    });

/// Il cerchio di un progetto: il suo logo se c'è, altrimenti l'iniziale su fondo
/// tinto. Una chat libera ha l'icona al posto dell'iniziale.
class PhoneAvatarCircle extends ConsumerWidget {
  final String name;
  final String? projectPath;
  final bool hasLogo;
  final IconData? icon;
  final double size;

  const PhoneAvatarCircle({
    super.key,
    required this.name,
    this.projectPath,
    this.hasLogo = false,
    this.icon,
    this.size = 44,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final logo = hasLogo && projectPath != null
        ? ref.watch(phoneProjectLogoProvider(projectPath!)).valueOrNull
        : null;
    final face = logo != null
        ? Image.memory(
            logo,
            fit: BoxFit.cover,
            // Una miniatura piccola: si decodifica alla sua dimensione reale.
            cacheWidth: (size * 3).round(),
            errorBuilder: (context, error, stack) => _initial(),
          )
        : _initial();
    return ExcludeSemantics(
      child: ClipOval(
        child: SizedBox(width: size, height: size, child: face),
      ),
    );
  }

  Widget _initial() {
    final letter = name.trim().isEmpty ? '?' : name.trim().characters.first;
    final tint = icon != null ? HudTheme.accent : phoneAvatarTint(name);
    return ColoredBox(
      color: tint.withValues(alpha: 0.2),
      child: Center(
        child: icon != null
            ? Icon(icon, size: size * 0.45, color: tint)
            : Text(
                letter.toUpperCase(),
                style: TextStyle(
                  color: Color.lerp(tint, Colors.white, 0.2),
                  fontSize: size * 0.42,
                  fontWeight: FontWeight.w700,
                ),
              ),
      ),
    );
  }
}

/// Il colore di un progetto senza logo, sempre lo stesso per lo stesso nome:
/// uno dei neon, scelto da una somma dei caratteri (stabile fra un avvio e
/// l'altro, a differenza di `hashCode`).
Color phoneAvatarTint(String name) {
  var sum = 0;
  for (final c in name.trim().toLowerCase().codeUnits) {
    sum = (sum * 31 + c) & 0x7fffffff;
  }
  return Neon.accents[sum % Neon.accents.length];
}
