# 🔐 Guida: Come Ottenere un Token Facebook Valido

> **⚠️ Nota (2026-10-01):** la configurazione dei social DENTRO BrainiacPlus
> (Impostazioni → Servizi, la card Instagram/Facebook sulla plancia) è stata
> tolta. Valgono solo i passaggi lato Meta (app sviluppatore, token, prove
> sulla Graph API); quelli «in BrainiacPlus» descrivono schermate che non
> esistono più.

## ⚠️ Problema Attuale
Il token che hai fornito è **scaduto** o **invalidato**. Facebook riporta:
```
Error validating access token: The session is invalid because the user logged out.
```

## 📋 Informazioni App Facebook
- **App ID**: `2102048307277114`
- **App Secret**: `<APP_SECRET>` (era scritto in chiaro in questo file fino al 2026-11-23: va **rigenerata in Meta** → Impostazioni app → Di base; il vecchio valore resta nella storia git)
- **Nome App**: BraniacPlus (presumibilmente)

---

## 🔄 Come Generare un Nuovo Token

### Opzione 1: Facebook Graph API Explorer (Raccomandato per Testing)

1. **Vai su Facebook Graph API Explorer**
   ```
   https://developers.facebook.com/tools/explorer/
   ```

2. **Seleziona la tua App**
   - In alto a destra, nel menu dropdown "Meta App"
   - Seleziona l'app `2102048307277114` (BraniacPlus)

3. **Genera User Access Token**
   - Clicca su "Generate Access Token"
   - Accetta i permessi richiesti

4. **Richiedi i Permessi Necessari**
   - Clicca su "Permissions" (sotto il token)
   - Aggiungi questi permessi:
     - ✅ `pages_show_list` - Per vedere le tue pagine
     - ✅ `pages_read_engagement` - Per leggere engagement delle pagine
     - ✅ `pages_manage_posts` - Per pubblicare post
     - ✅ `publish_to_groups` - Se vuoi pubblicare in gruppi
   
5. **Copia il Token**
   - Il token apparirà nel campo "Access Token"
   - **IMPORTANTE**: Questo è un token temporaneo (1-2 ore)

6. **Estendi il Token (Opzionale ma Raccomandato)**
   ```bash
   curl -X GET "https://graph.facebook.com/v18.0/oauth/access_token?\
   grant_type=fb_exchange_token&\
   client_id=2102048307277114&\
   client_secret=<APP_SECRET>&\
   fb_exchange_token=IL_TUO_TOKEN_BREVE"
   ```
   Questo restituirà un token che dura **60 giorni**.

---

### Opzione 2: OAuth Flow (Per Produzione)

Per un'app in produzione, dovresti implementare il flusso OAuth completo:

```dart
// Nel tuo Flutter app
import 'package:flutter_facebook_auth/flutter_facebook_auth.dart';

Future<void> loginWithFacebook() async {
  final LoginResult result = await FacebookAuth.instance.login(
    permissions: [
      'pages_show_list',
      'pages_read_engagement', 
      'pages_manage_posts',
    ],
  );

  if (result.status == LoginStatus.success) {
    final AccessToken accessToken = result.accessToken!;
    print('Token: ${accessToken.tokenString}');
    
    // Invia questo token al backend
    sendTokenToBackend(accessToken.tokenString);
  }
}
```

---

### Opzione 3: Test Token dalla Dashboard

1. Vai su: https://developers.facebook.com/apps/2102048307277114/dashboard/
2. Settings → Basic
3. Cerca "App Token" o genera un "User Token" per testing

---

## 🧪 Dopo Aver Ottenuto il Nuovo Token

### Aggiorna il token

Il vecchio backend Go (con il suo `.env`) non esiste più:
conserva il nuovo token dove lo legge l'integrazione che lo usa.

Sostituisci `FACEBOOK_TOKEN` con il nuovo token:
```env
FACEBOOK_TOKEN=IL_TUO_NUOVO_TOKEN_QUI
```

## 🚀 Prossimi Passi

1. ✅ Ottieni un nuovo token usando uno dei metodi sopra
2. ✅ Aggiorna il token dove lo legge l'integrazione
3. ✅ Verificalo con Graph API Explorer
4. ✅ Se funziona, implementa l'OAuth flow nell'app Flutter
5. ✅ Testa le automazioni end-to-end

---

## 📞 Supporto

Se hai problemi:
1. Controlla i log dell'app
2. Usa Graph API Explorer per debugging: https://developers.facebook.com/tools/explorer/
3. Verifica i permessi dell'app su: https://developers.facebook.com/apps/2102048307277114/
