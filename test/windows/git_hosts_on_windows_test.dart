// Git, GitHub and GitLab on a real Windows machine (the windows-build
// workflow): the section of Connessioni, the servers' answers, and the
// machine's own git, shell and ssh-keygen with the accounts. The same tests
// as on Linux, but for the ones about Unix permissions.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../core/git_hosts/git_host_api_test.dart' as api;
import '../core/git_hosts/git_host_test.dart' as host;
import '../core/git_hosts/git_remote_test.dart' as remote;
import '../core/git_hosts/on_this_machine_test.dart' as machine;
import '../core/git_hosts/publish_destination_test.dart' as destination;
import '../core/git_hosts/ssh_test.dart' as ssh;
import '../features/connections/git/git_section_test.dart' as section;

void main() => group('the Git servers on Windows', () {
  machine.main();
  host.main();
  api.main();
  remote.main();
  destination.main();
  ssh.main();
  section.main();
}, skip: !Platform.isWindows ? 'only on Windows' : false);
