# 🔧 Backend Agent

**Dominio**: `gateway/`

Il vecchio backend REST è stato rimosso il 2026-11-22. Il gateway è il
bordo MCP di BrainiacPlus: solo su `127.0.0.1:9466`, con il ponte
`brainiac-gateway bridge` per Claude Code e Claude Desktop; le chiamate
social alla Graph API arrivano con la parte B. La 8080 appartiene al
container Docker `llamacpp`. Design:
`docs/superpowers/specs/2026-11-22-go-gateway-design.md`.

---

## 🎯 Responsabilità

- Gateway Go: server MCP (`/mcp`, `/health`) e ponte stdio↔HTTP
- Graph API Facebook/Instagram: parte B, non ancora costruita
- Solo loopback, mai esposto in rete

---

## 📁 Files Owned

```
gateway/
├── go.mod                            # Go module definition
├── gate.sh                           # Gate Go: gofmt, vet, test -race, govulncheck
├── cmd/brainiac-gateway/             # Binario: gateway e `bridge`
└── internal/
    ├── bridge/                       # Ponte stdio↔HTTP (Claude Code/Desktop)
    ├── edge/                         # HTTP su 127.0.0.1, Host/Origin
    ├── mcpfront/                     # MCP Streamable HTTP
    ├── core/                         # JSON-RPC verso il cuore Dart
    └── meta/                         # Helper della Graph API (parte B)
```

---

## 🚀 Comandi

```bash
# Gate completo
cd gateway && ./gate.sh

# Test
cd gateway && go test ./...
```
