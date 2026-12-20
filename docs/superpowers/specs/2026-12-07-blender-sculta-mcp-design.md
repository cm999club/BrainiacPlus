# Blender e Sculta come server MCP — design

Data: 2026-12-07 · Scelta dell'utente: **blender-mcp-rs + Sculta** (card nel
thread «Aggiornare integrazione Blender con Rust MCP», 7/12 sera).

## Perché

Prima di oggi BrainiacPlus non aveva niente di Blender nel codice: il server
«Blender» che l'utente usa è quello di Blender Lab collegato a Claude Desktop,
non all'app. L'agente dell'app deve poter fare 3D in due modi:

1. **Blender vero**, guidato da fuori: `blender-mcp-rs`.
2. **Modellazione leggera senza Blender**: Sculta (fino al 7/12 si chiamava
   Forma, `forma-mcp`).

## Fatti verificati (7/12/2026, sorgenti scaricati)

| | blender-mcp-rs | Sculta |
|---|---|---|
| Versione fissata | crate `blender-mcp-rs` **1.9.0** (8/8/2026) | npm `sculta-3d` **0.4.6** (7/12/2026) |
| Licenza | MIT (anche l'addon, © Siddharth Ahuja) | **GPL-3.0-or-later** dalla 0.4.2 (0.4.0–0.4.1 erano MIT) |
| Repository | `JLFN/blender-mcp-rs` (0 stelle, 11 commit) | `wrong-nebula/sculta` (prima `wrong-nebula/forma`, primo rilascio 2/12) |
| Avvio | binario `blender-mcp-rs`, stdio, `rmcp` 3.1 | `npx -y sculta-3d@0.4.6 mcp`, stdio, WASM in Node |
| Collegamento | addon `addon/addon.py` in Blender, socket TCP `127.0.0.1:9876` (`BLENDER_HOST`, `BLENDER_PORT`) | nessuno; `.blend` solo con un `blender` nel PATH (`BLENDER_BIN`) |
| Strumenti | 23: 4 locali (`get_scene_info`, `get_object_info`, `get_viewport_screenshot`, `execute_blender_code`) + PolyHaven, Hyper3D Rodin, Sketchfab, Hunyuan3D, `asset_creation_strategy` | 4: `eval`, `inspect`, `tx`, `export` (~900 token di schema) |
| Rete | gli strumenti degli asset vanno su `api.polyhaven.com`, `hyperhuman.deemos.com`, `fal.run`, `api.sketchfab.com` | nessuna |

Note:

- `execute_blender_code` esegue Python qualunque dentro Blender, con i
  permessi della persona.
- Hunyuan3D in modalità locale chiama `http://localhost:8081`: è la porta di
  llamacpp (Qwen). Resta fuori dagli strumenti permessi di partenza.
- `export` di Sculta scrive dove gli si dice (crea anche le cartelle): nessun
  confine suo, quindi conta la conferma per chiamata.
- I benchmark di Sculta (pass rate, token) sono dell'autore.

## Licenze e uso commerciale (beta del 12/12)

- blender-mcp-rs e l'addon: MIT, nessun vincolo oltre l'avviso.
- Sculta: GPL-3.0. Lo usiamo **solo come programma separato** lanciato da
  `npx` sulla macchina della persona, come Heretic: l'app non lo contiene, non
  lo distribuisce e non lo linka. Mai il suo codice nel repository o nel
  bundle. Se un giorno lo mettiamo nel bundle, va con il suo sorgente e la sua
  licenza.

## Cosa cambia (fase 1, questo PR)

Due **modelli pronti** in più nel modulo «Aggiungi server» della pagina MCP
(`McpServerTemplate`), accanto a Playwright, File, Git…:

- **`blender`** → comando `blender-mcp-rs` (trovato anche in `~/.cargo/bin`
  da `resolveMcpLaunch`), tempo massimo 120 s, strumenti permessi di partenza
  solo i 4 locali. Gli strumenti degli asset si accendono dalla card del
  server, uno per uno, se la persona li vuole. Installazione mostrata nella
  nota: `cargo install blender-mcp-rs --version 1.9.0 --locked`, poi l'addon
  (`addon/addon.py` del crate) in Blender e «Connect» nella barra laterale.
- **`sculta`** → `npx -y sculta-3d@0.4.6 mcp`, suggerimento per il modello:
  salvare con percorsi assoluti dentro il progetto.

Come ogni server aggiunto partono **non fidati**: ogni chiamata chiede in chat,
in background è rifiutata. Il modello porta tre campi nuovi facoltativi
(`allowedTools`, `timeoutSeconds`, `hint`) e un `install` con la versione
fissata, che la guardia «ogni modello è fissato a una versione» accetta per
un binario installato a parte.

## Dopo (fasi seguenti, non in questo PR)

- Installazione dalla card con un clic (`cargo install` a versione fissa,
  addon copiato nella cartella degli addon di Blender) e stato «Blender
  collegato / addon spento».
- Sculta e Blender come app del progetto (`craft.json`), con le root del
  progetto nel suggerimento.
- Anteprima delle PNG di Sculta nel pannello dei file della chat.
