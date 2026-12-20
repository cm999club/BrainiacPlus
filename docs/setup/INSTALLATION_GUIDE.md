# 🛠️ Guida di Installazione Completa

Il vecchio backend REST è stato rimosso: oggi si installa l'app Flutter,
che porta con sé il gateway MCP (`brainiac-gateway`, solo `127.0.0.1:9466`).
La 8080 appartiene al container Docker `llamacpp`.

## 📋 Prerequisiti

- Flutter SDK (con Dart SDK incluso)
- Linux: toolchain GTK/CMake richiesta da `flutter doctor`
- Go ≥ 1.27, per il gateway: obbligatorio per la build release (`flutter build linux --release` si ferma senza); in debug e profile, senza Go o con uno più vecchio, la build avvisa e l'app gira senza gateway
- Android: Android SDK (per il volto «telefono» dell'app)
- Un motore AI locale a scelta (Ollama, DwarfStar, llama.cpp), solo su loopback

---

## 📱 Setup Flutter

```bash
# Scarica Flutter SDK
# https://flutter.dev/docs/get-started/install

# Aggiungi Flutter al PATH
export PATH="$PATH:/path/to/flutter/bin"

# Verifica
flutter --version
flutter doctor
```

### Installa dipendenze del progetto

```bash
cd ~/BrainiacPlus
flutter pub get
```

### Avvia l'App

```bash
flutter run -d linux
```

---

## 📚 Comandi Utili

```bash
# Dipendenze
flutter pub get
flutter pub upgrade

# Formattazione, analisi e test
dart format lib test
flutter analyze
flutter test

# Pulizia
flutter clean
```

---

## 🐛 Troubleshooting

### La porta 8080 è occupata

È il container Docker `llamacpp`:
```bash
sudo docker stop llamacpp
```

---

## ✅ Checklist di Completamento

- [ ] Flutter SDK installato (`flutter doctor` senza errori bloccanti)
- [ ] Dipendenze installate (`flutter pub get`)
- [ ] `flutter run -d linux` apre l'app

---

## 🎉 Prossimi Passi

1. Leggi `docs/architecture/SYSTEM_ARCHITECTURE.md` per la visione d'insieme
2. Per Facebook e Instagram vedi `FACEBOOK_TOKEN_GUIDE.md` e `INSTAGRAM_QUICK_START.md`
