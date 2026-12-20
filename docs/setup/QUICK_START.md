# ⚡ Quick Start - 5 Minuti

BrainiacPlus è un'app Flutter (Linux primaria, Android secondaria) con AI
locale. **Il vecchio backend REST non esiste più**: niente da avviare a mano. Il
gateway MCP (`brainiac-gateway`, solo `127.0.0.1`) lo lancia l'app; per una
build release serve Go ≥ 1.27, in debug se manca la build avvisa e basta.

---

## 🚀 Step 1: Installa Flutter

Segui https://docs.flutter.dev/get-started/install e verifica:

```bash
flutter --version
```

## 📦 Step 2: Scarica le dipendenze

```bash
cd ~/BrainiacPlus
flutter pub get
```

## ▶️ Step 3: Avvia l'app

```bash
flutter run -d linux
```

---

## ❓ Nota sulla porta 8080

La 8080 appartiene al container Docker `llamacpp`. Per liberarla (e liberare
la GPU): `sudo docker stop llamacpp`.

---

## 📚 Leggi Dopo

1. `INSTALLATION_GUIDE.md` - Installazione completa
2. `docs/architecture/SYSTEM_ARCHITECTURE.md` - Visione d'insieme
