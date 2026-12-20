import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Contatore di richieste «apri l'overlay della chat»: chi vuole aprirlo
/// (la striscia del sentito, un domani una notifica) lo incrementa; la
/// DashboardScreen — l'unica che possiede il BuildContext del bottom
/// sheet — lo ascolta e apre. Prima di questo, l'apertura era un metodo
/// privato: la voce rispondeva in una chat che nessuno poteva vedere.
final chatOverlayRequestProvider = StateProvider<int>((ref) => 0);
