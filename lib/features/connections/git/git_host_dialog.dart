import 'package:material_ui/material_ui.dart';

import '../../../core/git_hosts/git_host.dart';
import '../../../core/git_hosts/publish_destination.dart';
import '../../../core/l10n/l10n.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/dialogs/room_dialog.dart';
import '../../../core/widgets/glass/glass_kit.dart';
import 'git_host_form.dart';

/// Connects the server of [place] from wherever the person is: the same
/// steps as Connessioni, over what they were doing. The account, or null
/// when they closed it. With [again] the server is known and only its token
/// is asked for.
Future<GitHostAccount?> showGitHostConnect(
  BuildContext context,
  PublishPlace place, {
  bool again = false,
}) => showRoomDialog<GitHostAccount>(
  context,
  builder: (context) {
    final server = place.server!;
    void done(GitHostAccount account) => Navigator.of(context).pop(account);
    return RoomDialog(
      key: const ValueKey('git.connect'),
      closeKey: const ValueKey('git.connect.close'),
      title: context.l10n.saveVConnect(place.name),
      icon: AppIcons.plug,
      size: RoomDialogSize.wide,
      maxHeight: 720,
      autoFocus: false,
      body: [
        // The fields and the choices of Connessioni, in a room's dialog.
        Theme(
          data: glassTheme(Theme.of(context)),
          child: Padding(
            padding: const EdgeInsets.only(top: 6),
            child:
                again || (place.kind!.hasApi && server != GitServer.gitlabCom)
                ? GitHostForm(
                    server: (server: server, kind: place.kind!),
                    onDone: done,
                  )
                : server == GitServer.gitlabCom
                ? GitHostForm(gitlabCom: true, onDone: done)
                : GitHostForm(address: '${server.base}', onDone: done),
          ),
        ),
      ],
      cancel: RoomAction(
        key: const ValueKey('git.connect.cancel'),
        label: context.l10n.commonCancel,
        onPressed: () => Navigator.of(context).pop(),
      ),
    );
  },
);
