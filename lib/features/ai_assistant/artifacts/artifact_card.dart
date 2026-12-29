import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/bar/island_bar.dart';
import '../../../core/widgets/bar/rail_frame.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'artifact_scope.dart';
import 'artifact_view.dart';
import 'chat_file_row.dart';
import 'chat_artifact.dart';

/// Un artefatto dentro la risposta: una riga sola col titolo, il genere e
/// quante righe, che si apre nel pannello accanto alla chat (o a pagina
/// intera, se la finestra è stretta). Il contenuto non scorre nella
/// conversazione: una pagina di 200 righe spingeva via tutto il resto.
class ArtifactCard extends StatelessWidget {
  final ChatArtifact artifact;

  const ArtifactCard({super.key, required this.artifact});

  @override
  Widget build(BuildContext context) {
    final scope = ArtifactScope.watch(context);
    if (scope != null) {
      // Il pannello aperto su questo artefatto segue la risposta mentre
      // arriva. Dopo il disegno: avvisare durante il build è vietato.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        scope.follow(artifact);
      });
    }
    final isOpen = scope?.open?.id == artifact.id;
    final edited =
        scope?.draft(ArtifactController.artifactKey(artifact)) != null;
    final l10n = context.l10n;
    final kind = artifactKindLabel(context, artifact);
    final meta = !artifact.complete
        ? '$kind · ${l10n.artifactWriting}'
        : edited
        ? '$kind · ${l10n.artifactLines(artifact.lineCount)} · '
              '${l10n.artifactEdited}'
        : '$kind · ${l10n.artifactLines(artifact.lineCount)}';
    return ChatFileRow(
      key: ValueKey('artifact.card.${artifact.id}'),
      icon: artifactIcon(artifact.type),
      title: artifact.title,
      meta: meta,
      isOpen: isOpen,
      busy: !artifact.complete,
      onTap: () => openArtifact(context, artifact),
    );
  }
}

/// Apre [artifact]: nel pannello accanto alla chat quando c'è posto,
/// altrimenti in una pagina sua.
void openArtifact(BuildContext context, ChatArtifact artifact) {
  final scope = ArtifactScope.maybeOf(context);
  if (scope != null && scope.dockable) {
    scope.show(artifact);
    return;
  }
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: HudTheme.background,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (BarHost.desktop)
                IslandBar(
                  title: artifact.title,
                  leading: Icon(artifactIcon(artifact.type)),
                ),
              Expanded(
                child: ArtifactView(
                  artifact: artifact,
                  onClose: () => Navigator.of(context).maybePop(),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

IconData artifactIcon(ArtifactType type) => switch (type) {
  ArtifactType.markdown => AppIcons.fileText,
  ArtifactType.html => AppIcons.globe,
  ArtifactType.code => AppIcons.fileCode,
  ArtifactType.svg => AppIcons.fileImage,
};

String artifactKindLabel(BuildContext context, ChatArtifact artifact) {
  final l10n = context.l10n;
  return switch (artifact.type) {
    ArtifactType.markdown => l10n.artifactKindDocument,
    ArtifactType.html => l10n.artifactKindHtml,
    ArtifactType.svg => l10n.artifactKindSvg,
    ArtifactType.code =>
      artifact.language == null
          ? l10n.artifactKindCode
          : '${l10n.artifactKindCode} ${artifact.language}',
  };
}
