import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/device_link/local_name.dart';

/// Il nome di casa di questo computer (`<nome>.local`) da mettere nel QR,
/// o null senza Avahi. Il telefono lo usa quando gli indirizzi del QR non
/// rispondono più, per esempio dopo che il router ne ha dato un altro.
///
/// Sotto `flutter test` è null: il QR dei test non dipende da un Avahi
/// acceso sulla macchina che li fa girare.
final localMachineNameProvider = Provider<String?>(
  (ref) => Platform.environment['FLUTTER_TEST'] == 'true'
      ? null
      : localNameOfThisMachine(),
);
