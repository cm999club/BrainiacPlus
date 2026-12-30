import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/companion/core_providers.dart';
import 'rail_frame.dart';

/// Whether the Core already has its place, so that the page around [context]
/// draws none: out on the desktop, or in the Binario when it cannot live out
/// there. There is always one, never two (the user's rule of 2026-12-29).
/// Only where neither is — a page by itself — does the page draw it.
bool coreElsewhere(BuildContext context, WidgetRef ref) =>
    ref.watch(coreOutsideProvider) || RailFrame.isShown(context);
