# Servizi locali dentro l'app — design

Data: 2026-12-15. Richiesta dell'utente (thread «Bring loopback tools inside
the app»): fare per tutti i servizi sul loopback quello che si è fatto per
WhatsApp (OpenWA nella vista web dentro BrainiacPlus), così da avere tutto in
un posto, gestito dall'app, coi log più facili da leggere. Ramo
`claude/project-thread-vzkrcz`.

## Risposta breve: sì, con due limiti

**Sì** per «un posto solo»: un elenco di tutti i servizi, chi risponde, la
loro pagina dentro l'app (alle stesse regole di WhatsApp) e i loro log.

**No** a due letture della richiesta, che peggiorerebbero le cose:

1. **I servizi non diventano processi dell'app.** Restano container Docker,
   unità systemd e script come oggi; l'app li mostra, li apre, ne legge i log
   e (fase 3) li avvia e ferma. Come processi figli morirebbero chiudendo la
   finestra (WhatsApp, n8n, le statistiche SEO), e `ollama.service` è un
   servizio di sistema che l'app comanda solo via `pkexec systemctl`.
2. **Non tutto ha una pagina.** Ollama, DS4, Rizzo Flow, il gateway, OTLP, il
   collegamento dei telefoni sono API: per loro il guadagno è stato + log,
   non una vista web.

## Pro e contro (onesti)

Pro:
- Una finestra sola: niente schede del browser da ritrovare.
- Lo stesso perimetro per tutti: la vista apre solo `http` sull'host di
  loopback e sulla **porta esatta** del servizio (`loopbackPageAllows`); un
  link verso internet, un'altra porta locale, `file:` o `javascript:`
  restano fuori. Nessuno script dell'agente gira in queste viste.
- I cookie delle pagine locali non stanno nel Chrome di tutti i giorni.
- Un catalogo solo (`kLocalServices`): un'integrazione nuova è una riga.

Contro:
- **WebKitGTK non è Chrome.** ComfyUI e Grafana sono pagine pesanti
  (canvas, WebGL): in WebKitGTK possono andare più lente o avere difetti. Per
  questo ogni pagina ha **«Apri nel browser»** nella barra, sulla pagina che
  stava mostrando.
- **Vista nativa sopra Flutter**: copre ciò che le si apre sopra. Si nasconde
  quando non è in cima (come WhatsApp), ma niente pannelli flottanti sopra.
- **Memoria**: ogni pagina aperta è un processo WebKit in più (non misurato).
- **Accessi**: WhatsApp è l'unico che l'app firma da sola (chiave della
  sessione personale). n8n, Grafana, Umami, Plausible chiedono la loro
  password nella vista; accedere per la persona vuol dire custodire altre
  chiavi, da decidere servizio per servizio.
- **Log**: leggerli in un posto sì; copiarli nell'app no (doppioni, e i log
  di OpenWA contengono numeri di telefono). Solo a richiesta, mai al modello,
  come «Dettagli» di WhatsApp.

## Inventario (letto nel codice il 2026-12-15)

| Servizio | Porta | Chi lo fa girare | Pagina | Prima | Ora |
|---|---|---|---|---|---|
| Ollama | 11434 | systemd `ollama.service` | — | log nel Registro del motore | + riga, Log |
| DS4 | 8000 | `ds4ctl` | — | log nel Registro | + riga, Log |
| Qwen (llama.cpp) | 8081 | `qwenctl` | `/` (chat di llama-server) | nessuna pagina | Apri qui, Log |
| Rizzo Flow | 8017 | `rizzoctl` | — | — | riga |
| llama.cpp (container della workstation, non dell'app) | 8080 | Docker `llamacpp` | `/` | — | riga, Apri qui |
| ComfyUI | 8188 | Docker `comfyui` | `/` | browser esterno | **dentro l'app**, Log |
| WhatsApp (OpenWA) | 2790 | Docker `openwa-personale` | `/chats` | dentro l'app | invariato, + riga |
| n8n | 5678 | Docker `n8n` | `/` | browser esterno | **dentro l'app** |
| SearXNG | 8888 | Docker `searxng` | `/` | — | riga, Apri qui |
| SerpBear · SEOnaut · Umami · Plausible | 3010 · 9010 · 3011 · 8010 | Docker `brainiac-seo-*` | `/` | dentro l'app | vista comune |
| Grafana | 3001 | Docker `grafana` | `/` (anche `localhost`) | browser esterno | riga, Apri qui |
| Prometheus | 9090 | Docker `prometheus` | `/` | — | riga, Apri qui |
| OTLP (openlit) | 4318 | Docker | — | — | riga |
| Gateway MCP | 9466 | l'app | — | card Client collegati | riga |
| Telefoni (device link) | 9465 | l'app | — (TLS) | — | riga |
| Metriche dell'app | 9464 | l'app | — | — | riga |
| Blender (addon MCP) | 9876 | Blender | — | — | riga |

L'OpenWA di un altro progetto (`openwa-api`, 2785) non è nell'elenco e non si tocca.

## Fasi

**F1 — fatto su questo ramo**
- `lib/core/local_services/local_services.dart` (Dart puro): il catalogo e la
  regola della vista. Il test confronta ogni porta con la costante che l'app
  usa già (OpenWA, n8n, ComfyUI, SearXNG, gateway, Grafana, SEO).
- `lib/core/webview/embedded_web_view.dart`: la vista che WhatsApp aveva
  dentro di sé, ora comune (`OpenWaWebView` resta come nome per WhatsApp).
- `features/connections/local_services/`: `LocalWebScreen` (barra con
  «Apri nel browser» e «Ricarica», errore leggibile) e `openLocalPage`; la
  sezione **«Servizi locali»** in Connessioni (stato con una stretta di mano
  TCP per porta, senza mandare niente; «Apri qui» solo se risponde; «Log»
  dove l'app ne ha già uno; «non è dell'app» sul container della
  workstation).
- n8n («Apri n8n») e ComfyUI («Apri ComfyUI», «Apri in ComfyUI» dei
  workflow) si aprono dentro l'app; un ComfyUI spostato su un'altra porta va
  ancora al browser (`comfyPageOpenerProvider`). Le pagine SEO usano la vista
  comune.

**F2 — una pagina dei log per tutti**
`LocalLogSource` per servizio: `docker logs --tail N` solo per i container
dell'app (le porte d'ingresso che esistono: `OpenWaContainerControl`,
`ComfyContainerControl`, quelli SEO), `journalctl -u ollama.service`,
i file di `~/ai/logs` (qwen, ds4, rizzo) e `~/.brainiac/logs/gateway.log`.
Pagina unica con ricerca, copia e «Aggiorna»; a richiesta, mai al modello.

**F3 — avvia e ferma dalla riga**
Solo per chi ha già un controllo nell'app (OpenWA, ComfyUI, SEO, Ollama,
Qwen/DS4/Rizzo, gateway): la riga chiama quel controllo, nessuna strada nuova
verso Docker o systemd.

**F4 — le altre porte d'ingresso dentro l'app**
Il chip GPU della chat e il dashboard degli agenti aprono Grafana nella vista;
la sezione Ricerca apre SearXNG; il Registro del motore di Qwen offre la sua
chat.

**F5 — da decidere con l'utente**
Accesso automatico per n8n e Grafana (chiavi da custodire); stato dei
servizi nel Centro di controllo e nell'estensione GNOME; un avviso quando un
servizio usato cade.

## Non verificato

- Niente è stato provato sul PC: solo test e analisi nel cloud.
- I nomi dei container di SearXNG, Grafana, Prometheus e openlit vengono dai
  documenti del repository, non da `docker ps`: per ora sono solo testo.
- ComfyUI, n8n e Grafana in WebKitGTK non sono stati aperti dal vivo.
