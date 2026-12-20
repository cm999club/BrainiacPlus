import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:flutter_test/flutter_test.dart';

/// A [ModelLogo] of [maker]: what a test of a screen that names a model
/// looks for. [badge] and [size], when given, must match too; to say there
/// is no badge, read the widget's `badge`.
Finder findModelLogo(ModelMaker maker, {ModelMaker? badge, double? size}) =>
    find.byWidgetPredicate(
      (w) =>
          w is ModelLogo &&
          w.maker == maker &&
          (badge == null || w.badge == badge) &&
          (size == null || w.size == size),
      description:
          'ModelLogo(${maker.name}'
          '${badge == null ? '' : ' + ${badge.name}'}'
          '${size == null ? '' : ', $size px'})',
    );
