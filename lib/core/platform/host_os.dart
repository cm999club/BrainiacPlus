import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'host_os_kind.dart';

export 'host_os_kind.dart';

/// The host OS of this process. Tests override it.
final hostOsProvider = Provider<HostOs>(
  (ref) => hostOsFrom(Platform.operatingSystem),
);
