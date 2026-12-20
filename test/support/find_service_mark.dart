import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/widgets/service_mark.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// A [ServiceMark] of [logos], in that order: what a test of a screen that
/// names an engine looks for. [size], when given, must match too.
Finder findServiceMark(List<ServiceLogo> logos, {double? size}) =>
    find.byWidgetPredicate(
      (w) =>
          w is ServiceMark &&
          listEquals(w.logos, logos) &&
          (size == null || w.size == size),
      description:
          'ServiceMark(${logos.map((l) => l.name).join(' + ')}'
          '${size == null ? '' : ', $size px'})',
    );
