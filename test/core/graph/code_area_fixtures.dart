import 'package:brainiac_plus/core/graph/source_graph.dart';

/// Code files per folder of a project shaped like bp (F7 spec §4.1): a
/// Flutter app whose `lib/presentation/screens/` holds half of its 214 code
/// files, spread over 17 leaves. Folder names and counts are bp's, read on
/// 2026-10-13; the files in them are invented.
const Map<String, int> bpShapeFolders = {
  'lib': 3,
  'lib/core': 1,
  'lib/core/constants': 1,
  'lib/core/deep_links': 1,
  'lib/core/enums': 1,
  'lib/core/services': 2,
  'lib/core/themes': 1,
  'lib/core/utils': 3,
  'lib/data/models': 25,
  'lib/data/repositories': 17,
  'lib/data/services': 9,
  'lib/notifications': 1,
  'lib/presentation/providers': 17,
  'lib/presentation/screens/admin': 1,
  'lib/presentation/screens/auth': 4,
  'lib/presentation/screens/auth/widgets': 8,
  'lib/presentation/screens/booking': 2,
  'lib/presentation/screens/booking/widgets': 1,
  'lib/presentation/screens/cart': 1,
  'lib/presentation/screens/cart/widgets': 14,
  'lib/presentation/screens/cloud': 1,
  'lib/presentation/screens/cloud/widgets': 9,
  'lib/presentation/screens/creator': 1,
  'lib/presentation/screens/discover': 1,
  'lib/presentation/screens/events': 5,
  'lib/presentation/screens/events/widgets': 2,
  'lib/presentation/screens/events/widgets/chat': 7,
  'lib/presentation/screens/follow': 1,
  'lib/presentation/screens/home': 1,
  'lib/presentation/screens/home/widgets': 10,
  'lib/presentation/screens/inventory': 1,
  'lib/presentation/screens/messages': 3,
  'lib/presentation/screens/order': 3,
  'lib/presentation/screens/order/widgets': 8,
  'lib/presentation/screens/personal': 2,
  'lib/presentation/screens/personal/widgets': 13,
  'lib/presentation/screens/product': 1,
  'lib/presentation/screens/product/widgets': 5,
  'lib/presentation/screens/reviews': 1,
  'lib/presentation/screens/services': 1,
  'lib/presentation/screens/services/widgets': 1,
  'lib/presentation/widgets': 15,
  'lib/presentation/widgets/glassmorphism': 7,
  'supabase/functions/debug-login': 1,
  'supabase/functions/notify-order-status-change': 1,
};

/// Files of [bpShapeFolders] with bp's names: the ones the F7 spec's
/// examples cite (§4.1, §3.5). The rest of each folder is `file_<k>.dart`.
const Map<String, List<String>> bpShapeNamedFiles = {
  'lib/data/models': [
    'Cart.dart',
    'Product.dart',
    'User.dart',
    'cartItem.dart',
  ],
  'lib/data/repositories': ['cart_repository.dart'],
  'lib/data/services': ['supabase_service.dart'],
  'lib/presentation/providers': ['cart_provider.dart', 'user_provider.dart'],
  'lib/presentation/screens/cart/widgets': [
    'checkout_fab.dart',
    'checkout_screen.dart',
  ],
  'lib/presentation/screens/home': ['home_screen.dart'],
};

/// The code files of [bpShapeFolders]: [bpShapeNamedFiles], then
/// `<folder>/file_<k>.dart`, but `index.ts` for the edge functions.
List<String> bpShapeCodeFiles() => [
  for (final MapEntry(key: folder, value: count) in bpShapeFolders.entries)
    if (folder.startsWith('supabase/'))
      '$folder/index.ts'
    else ...[
      for (final name in bpShapeNamedFiles[folder] ?? const <String>[])
        '$folder/$name',
      for (var k = 0; k < count - (bpShapeNamedFiles[folder]?.length ?? 0); k++)
        '$folder/file_$k.dart',
    ],
];

/// A [SourceGraph] of the bp shape, with tests, documents and platform
/// files beside the code; [imports] maps a file to the files under `lib/`
/// it imports (project-relative), [extraFiles] adds files.
SourceGraph bpShapedGraph({
  Map<String, List<String>> imports = const {},
  List<String> extraFiles = const [],
}) {
  final files = [
    ...bpShapeCodeFiles(),
    ...extraFiles,
    'README.md',
    'docs/ARCHITECTURE.md',
    'test/cart_test.dart',
    'test/widget_test.dart',
    'android/app/src/main/kotlin/com/example/bp/MainActivity.kt',
    'ios/Runner/AppDelegate.swift',
  ];
  return SourceGraph.build(
    root: '/home/u/sviluppo/bp',
    files: files,
    packageName: 'bp',
    flutter: true,
    readDart: (file) => imports[file]
        ?.map((target) => "import 'package:bp/${target.substring(4)}';")
        .join('\n'),
  );
}
