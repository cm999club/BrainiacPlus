import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Chi sceglie i file di «Importa asset»: il selettore del sistema, più
/// file insieme. Nei test un finto, così nessuno apre finestre.
final craftAssetPickerProvider = Provider<Future<List<String>> Function()>(
  (ref) => () async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      dialogTitle: 'Importa asset nel progetto',
      withData: false,
    );
    return [
      for (final f in result?.files ?? const <PlatformFile>[])
        if (f.path != null) f.path!,
    ];
  },
);
