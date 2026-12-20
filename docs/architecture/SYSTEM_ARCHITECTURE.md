# 🏗️ Architettura del Sistema BrainiacPlus

> Aggiornato il 2026-11-23. Il vecchio backend REST (`go_backend/`, Gin, JWT,
> porta 8080) non esiste più; questa pagina descrive ciò che c'è oggi.

## Vista d'insieme

```
┌──────────────────────────┐   stdin/stdout    ┌─────────────────────────┐
│  App Flutter (cuore Dart)│◄─────────────────►│  brainiac-gateway (Go)  │
│  Linux · Android         │  JSON-RPC 2.0,    │  127.0.0.1:9466         │
│  strumenti, risorse, AI  │  un oggetto/riga  │  /health  /mcp          │
└────────────┬─────────────┘                   └────────────┬────────────┘
             │ loopback                                      │ HTTP + token bpgw_
             ▼                                               ▼
   Ollama · DS4 · llama.cpp                      Claude Code ── bridge ──┐
   (solo 127.0.0.1)                              Claude Desktop (.mcpb) ─┘
```

- **Cuore Dart** (`lib/`): UI, agente, strumenti MCP, impostazioni. Gli
  strumenti e le risorse restano suoi; il gateway li copia all'avvio.
- **Gateway Go** (`gateway/`, Go ≥ 1.27): il bordo MCP. Un binario solo, figlio
  dell'app, installato in `libexec/` del bundle da `linux/CMakeLists.txt`.
  Ascolta **solo** su `127.0.0.1:9466` e accetta solo `Host: 127.0.0.1:<porta>`.
  Una build release senza Go si ferma; in debug e profile avvisa e l'app gira
  senza gateway.
- **Ponte** (`brainiac-gateway bridge`): Claude Code lo lancia con
  `--token-file`, Claude Desktop dal `.mcpb`. A ogni connessione controlla che
  la porta sia di chi la usa (stesso uid), tiene viva la sessione MCP e, se il
  gateway non c'è, ripiega su `brainiac-mcp` (stdio) o dice che l'app è chiusa.
- **Social** (Facebook / Instagram, Graph API): arriva con la parte B del
  gateway; oggi `gateway/internal/meta/` tiene solo gli aiuti sicuri.
- **AI locale**: Ollama, DwarfStar (DS4), llama.cpp, tutti solo su loopback.

## Dove leggere i dettagli

| Argomento | Documento |
|---|---|
| Design del gateway | `docs/superpowers/specs/2026-11-22-go-gateway-design.md` |
| Collegare Claude Code / Desktop | `docs/mcp-server.md` |
| Istruzioni operative del progetto | `.claude/CLAUDE.md` (sezione «Mappa») |

## Tecnologie

| Componente | Tecnologia |
|---|---|
| App | Flutter / Dart, Riverpod |
| Gateway | Go 1.27, SDK MCP ufficiale |
| Contratto cuore ↔ gateway | JSON-RPC 2.0, fixture in `gateway/contract/` |
| AI | Ollama / DS4 / llama.cpp via API OpenAI `/v1` |
