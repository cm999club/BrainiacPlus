import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/desktop/gnome_extension.dart';
import 'package:brainiac_plus/features/companion/companion_frame.dart';
import 'package:brainiac_plus/features/companion/hands/hands_client.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_status.dart';
import 'package:brainiac_plus/features/dashboard/control_center/control_center_wire.dart';
import 'package:flutter_test/flutter_test.dart';

/// The GNOME Shell extension (linux/gnome-extension), the runner
/// (linux/runner/shell_panel.cc) and the app are three programs in three
/// languages: the names they share on the session bus and on the wire are
/// written in each, and nothing but this guard keeps them together.
void main() {
  const uuid = 'brainiacplus@cm999club.com';
  const extensionDir = 'linux/gnome-extension/$uuid';

  String code(String file) => File(file)
      .readAsStringSync()
      .replaceAll(RegExp(r'//[^\n]*'), '')
      .replaceAll(RegExp(r'\s+'), '');

  final panel = code('linux/runner/shell_panel.cc');
  final center = code('linux/runner/control_center.cc');
  final extension = code('$extensionDir/extension.js');
  final standIn = code('linux/gnome-extension/dev/fake_app.js');

  test('the same bus names and actions in the runner, in the extension and '
      'in its stand-in app', () {
    const names = [
      'com.cm999club.brainiac_plus.Panel',
      'panel-status',
      'panel-action',
      'panel-show',
    ];
    for (final name in names) {
      expect(panel.contains('"$name"'), isTrue, reason: 'runner: $name');
      expect(extension.contains("'$name'"), isTrue, reason: 'extension: $name');
      expect(standIn.contains("'$name'"), isTrue, reason: 'stand-in: $name');
    }
    // The app's own name and path are the GtkApplication's id.
    final id = RegExp(
      r'#defineAPPLICATION_ID"([^"]+)"',
    ).firstMatch(code('linux/runner/my_application.cc'));
    final cmakeId = RegExp(
      r'set\(APPLICATION_ID"([^"]+)"\)',
    ).firstMatch(code('linux/CMakeLists.txt'));
    final appId = (id ?? cmakeId)!.group(1)!;
    expect(extension.contains("APP_NAME='$appId'"), isTrue);
    expect(
      extension.contains("APP_PATH='/${appId.replaceAll('.', '/')}'"),
      isTrue,
    );
    expect(standIn.contains("application_id:'$appId'"), isTrue);
  });

  test('the runner keeps the status and the host for itself, and hands the '
      'shell\'s actions to the app', () {
    for (final method in [
      ControlCenterWire.status,
      ControlCenterWire.panelReady,
    ]) {
      expect(
        center.contains('g_strcmp0(method,"$method")==0'),
        isTrue,
        reason: method,
      );
    }
    for (final sent in [
      ControlCenterWire.panelHost,
      ControlCenterWire.panelAction,
    ]) {
      expect(
        center.contains('invoke_method(self->main_channel,"$sent",'),
        isTrue,
        reason: sent,
      );
    }
    // Only the app's engine speaks for the app.
    expect(center.contains('if(from_main&&args!=nullptr&&'), isTrue);
  });

  test('nobody outside sets the status: the action has a state and no '
      'handler to change it', () {
    expect(
      panel.contains('g_simple_action_new_stateful(kStatusAction'),
      isTrue,
    );
    expect(panel.contains('"change-state"'), isFalse);
  });

  test('one icon, not two: the tray icon steps aside and comes back', () {
    expect(center.contains('APP_INDICATOR_STATUS_PASSIVE'), isTrue);
    expect(center.contains('APP_INDICATOR_STATUS_ACTIVE'), isTrue);
    expect(
      code(
        'linux/runner/my_application.cc',
      ).contains('control_center_set_indicator(self->control_center,'),
      isTrue,
    );
  });

  test('the extension draws the version of the status the app writes, and '
      'asks only for what the app does', () {
    expect(
      extension.contains('STATUS_VERSION=$kControlStatusVersion;'),
      isTrue,
    );
    final asked = RegExp(
      r"_send\('(\w+)'",
    ).allMatches(extension).map((m) => m.group(1)).toSet();
    expect(asked, {
      ControlAction.cancelTask,
      ControlAction.openRoute,
      ControlAction.openProject,
      ControlAction.quit,
    });
  });

  test('the folder is named as its uuid, and the shell of this PC is among '
      'the versions it declares', () {
    final metadata =
        jsonDecode(File('$extensionDir/metadata.json').readAsStringSync())
            as Map<String, Object?>;
    expect(metadata['uuid'], uuid);
    expect(metadata['shell-version'], containsAll(['46', '50']));
    expect(File('$extensionDir/stylesheet.css').existsSync(), isTrue);
    expect(
      File('tool/install_gnome_extension.sh').readAsStringSync(),
      contains('UUID="$uuid"'),
    );
  });

  test('it holds no word of its own: every label comes with the status', () {
    // Italian words in the drawing code would be a second translation.
    final source = File(
      '$extensionDir/extension.js',
    ).readAsLinesSync().where((l) => !l.trimLeft().startsWith('//')).join('\n');
    for (final word in ['Esci', 'Apri', 'Agenti', 'Macchina', 'Ferma']) {
      expect(source.contains(word), isFalse, reason: word);
    }
  });

  group('the Core on the screen and its hands', () {
    final core = code('$extensionDir/core.js');
    final hands = code('$extensionDir/hands.js');

    test('the frame goes through the core-state action, set by the app '
        'only', () {
      expect(panel.contains('"core-state"'), isTrue);
      expect(core.contains("'core-state'"), isTrue);
      expect(standIn.contains("'core-state'"), isTrue);
      expect(
        panel.contains('g_simple_action_new_stateful(kCoreAction'),
        isTrue,
      );
      expect(
        center.contains('g_strcmp0(method,"${ControlCenterWire.core}")==0'),
        isTrue,
      );
      expect(core.contains('CORE_VERSION=$kCompanionFrameVersion;'), isTrue);
    });

    test('every mood of the app has its look, and every picture travels '
        'with the extension', () {
      final paint = code('$extensionDir/core_paint.js');
      for (final mood in CompanionMood.values) {
        expect(
          paint.contains('${mood.name}:{halo:'),
          isTrue,
          reason: mood.name,
        );
      }
      final pictures = RegExp(
        r"'(core-\w+\.png)'",
      ).allMatches(paint).map((m) => m.group(1)!).toSet();
      expect(pictures, hasLength(5));
      final cmake = File('linux/CMakeLists.txt').readAsStringSync();
      final script = File('tool/install_gnome_extension.sh').readAsStringSync();
      for (final name in {
        ...pictures,
        'core_paint.js',
        'core_panel.js',
        'core.js',
      }) {
        expect(File('$extensionDir/$name').existsSync(), isTrue, reason: name);
        expect(kGnomeExtensionFiles, contains(name));
        expect(cmake.contains('/$name"'), isTrue, reason: 'CMake: $name');
      }
      final brace = RegExp(r'core-\{([\w,]+)\}\.png').firstMatch(script)!;
      expect({
        for (final n in brace.group(1)!.split(',')) 'core-$n.png',
      }, pictures);
      expect(script.contains('core_paint.js'), isTrue);
      expect(script.contains('core_panel.js'), isTrue);
    });

    test('an approval is never an action on the bus: the app asks the shell '
        'itself which button was pressed', () {
      // The action names the request and nothing else.
      expect(
        core.contains("_send('coreVerdict',{request:approve.request});"),
        isTrue,
      );
      expect(hands.contains("if(op==='verdict')"), isTrue);
      // Before the pause, which stops only what moves.
      expect(
        hands.indexOf("op==='verdict'"),
        lessThan(hands.indexOf('this._pausedUntil)return')),
      );
      expect(
        center.contains('g_strcmp0(name,"${HandsClient.verdictMethod}")==0'),
        isTrue,
      );
      expect(center.contains('verdict?shell_panel_call_shell'), isTrue);
      expect(panel.contains('"org.gnome.Shell"'), isTrue);
      expect(
        panel.contains('g_strcmp0(self->panel_owner,self->shell_owner)!=0'),
        isTrue,
      );
      expect(
        panel.contains('call_hands(self,self->shell_owner,request'),
        isTrue,
      );
    });

    test('one Core only: she tells the app she is there, and an extension '
        'that does not leaves the app its own', () {
      expect(core.contains("'${ControlAction.coreHello}'"), isTrue);
      expect(center.contains('"${ControlAction.coreHello}"'), isFalse);
    });

    test('her panel sends an answer only to a plain question: one to an '
        'approval goes through the shell', () {
      final drawn = code('$extensionDir/core_panel.js');
      for (final action in [
        ControlAction.coreSay,
        ControlAction.coreRead,
        ControlAction.coreAnswer,
        ControlAction.coreOpenNotice,
        ControlAction.coreNewProject,
        ControlAction.coreNewChat,
      ]) {
        expect(drawn.contains("'$action'"), isTrue, reason: action);
      }
      expect(drawn.contains('coreVerdict'), isFalse);
      expect(drawn.contains('decide(approve,yes)'), isTrue);
    });

    test('nothing GNOME 50 refuses', () {
      // Unrecognized there: the whole extension, icon included, stays off.
      expect(core.contains('affectsInputRegion:'), isFalse);
    });

    test('the Core asks only for what the app does', () {
      for (final action in [
        ControlAction.coreTalk,
        ControlAction.coreStop,
        ControlAction.coreOpenChat,
        ControlAction.openRoute,
      ]) {
        expect(core.contains("'$action'"), isTrue, reason: action);
      }
    });

    test('the hands: one channel, one method, one path, one interface', () {
      expect(center.contains('"${HandsClient.channelName}"'), isTrue);
      expect(center.contains('"${HandsClient.method}"'), isTrue);
      const path = '/com/cm999club/brainiac_plus/Hands';
      const iface = 'com.cm999club.BrainiacPlus.Hands';
      expect(panel.contains('"$path"'), isTrue);
      expect(hands.contains("'$path'"), isTrue);
      expect(panel.contains('"$iface"'), isTrue);
      expect(hands.contains('<interfacename="$iface">'), isTrue);
      expect(panel.contains('"Do"'), isTrue);
      expect(hands.contains('<methodname="Do">'), isTrue);
    });

    test('the hands answer only the app', () {
      // The sender of every call must own the app's name on the bus.
      expect(hands.contains('invocation.get_sender()!==this._owner'), isTrue);
    });

    test('no Italian word in the drawing code: the menu comes with the '
        'frame', () {
      for (final file in [
        'core.js',
        'core_paint.js',
        'core_panel.js',
        'hands.js',
        'agent_marks.js',
      ]) {
        final source = File('$extensionDir/$file')
            .readAsLinesSync()
            .where((l) => !l.trimLeft().startsWith('//'))
            .join('\n');
        for (final word in ['Parla', 'Ferma', 'Apri', 'chat ']) {
          expect(source.contains(word), isFalse, reason: '$file: $word');
        }
      }
    });
  });
}
