import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'phone_session_client.dart';

/// Il testo che il telefono mostra quando il computer non risponde a una
/// richiesta. Se il computer non conosce il metodo, è una versione più vecchia:
/// il messaggio dice cosa fare, non il nome tecnico del metodo.
String phoneFailureText(PhoneApiException e, [AppLocalizations? l10n]) =>
    e.code == 'unknownMethod' ? (l10n ?? italianL10n).pmOldTab : e.reason;

/// Come [phoneFailureText], per un'azione (rinomina, usa una skill) invece di
/// una scheda: il computer più vecchio non sa ancora farla, e lo si dice così.
String phoneActionFailureText(PhoneApiException e, [AppLocalizations? l10n]) =>
    e.code == 'unknownMethod' ? (l10n ?? italianL10n).pmOldAction : e.reason;
