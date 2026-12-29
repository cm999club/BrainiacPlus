# Guidare l'interfaccia dal di fuori

Un processo esterno può chiedere a BrainiacPlus di fare qualcosa nella sua
interfaccia depositando un file in una cartella che l'app sorveglia. Stessa
forma della buca del server MCP (`docs/mcp-server.md`), altro contenuto.

```bash
D=~/.local/share/com.cm999club.brainiac_plus/ui-commands
printf '{"action":"openSidebar","requestedAt":"2026-10-07T09:00:00","source":"claude"}' \
  > "$D/$(date +%s%6N).json"
```

Il nome del file porta il timestamp: tiene l'ordine di arrivo senza un indice
da mantenere.

## Azioni

| azione | cosa fa | strada che usa |
|---|---|---|
| `openSidebar` | apre l'Isola della pagina, con tutte le sezioni | `IslandBar.openCurrent` |
| `goHome` | plancia, chat chiusa, niente sopra | `NavigationService.goHome` |
| `openSettings` | apre le impostazioni | `NavigationService.navigateToTab` |
| `openChat` | apre la conversazione | `chatOverlayRequestProvider` |
| `openConnections` | apre la pagina delle connessioni | `AppRoutes.connections` |
| `openCraftApps` | apre la pagina delle app creative | `AppRoutes.craftApps` |
| `newProject` | apre il wizard del nuovo progetto | `NewProjectWizard.show`, come Ctrl+N |
| `openPhones` | impostazioni, scheda Telefoni | `NavigationService.navigateToTab` con `SettingsTab.devices` |
| `linkPhone` | scheda Telefoni e foglio «Collega un telefono» col QR | come sopra, poi `showLinkDeviceSheet` |

`linkPhone` apre il foglio già sul QR di un telefono Android (dal 2026-12-09:
prima si fermava alla scelta del telefono, e da fuori nessuno poteva
cliccare «Ho l'app: mostra il QR») e crea un invito come il clic sul
pulsante: monouso, 10 minuti. Il
QR resta sullo schermo del computer: chi deposita il comando non lo riceve.

L'elenco è **chiuso**, e corto di proposito: ogni voce è qualcosa che l'app sa
già fare per conto suo, e passa dalla strada che userebbe un dito. Non c'è
«clicca a queste coordinate» — sarebbe un tasto finto con un altro nome, e
finirebbe in stati che l'interfaccia non può raggiungere davvero.

Un'azione sconosciuta viene **rifiutata**, non ignorata: il file finisce in
`ui-commands/rejected/` e il motivo compare nel log. Un comando buttato in
silenzio è un'azione che non parte e nessuno sa perché.

## Perché una buca e non un tasto simulato

Su GNOME/Wayland nessuno da fuori può dare la tastiera a questa finestra.
Misurato su questa macchina, non supposto:

- Mutter non instrada XTEST alle finestre native, quindi `xdotool` non arriva;
- `xdotool mousemove` lascia il puntatore fermo e `windowactivate` non prende
  il fuoco;
- `wmctrl -i -R` fallisce: `Cannot get current desktop properties
  (_NET_CURRENT_DESKTOP...)`, GNOME non lo pubblica;
- `ydotool` inietta davvero a livello kernel — una finestra zenity riceve — ma
  qui non arriva lo stesso, perché `gtk_window_present()` **alza** la finestra
  senza darle il fuoco: senza un timestamp di interazione umana GNOME la segna
  «richiede attenzione» e si ferma lì.

Un comando che l'app esegue da sé non ha bisogno di fuoco, non compete con chi
sta usando la macchina, e vale identico su Wayland nativo — quindi sopravvive
al giorno in cui `GDK_BACKEND=x11` uscirà dal launcher.

**Alzare la finestra non passa da qui**: l'app è una `GtkApplication` a istanza
singola, quindi rilanciare il binario chiama `activate`, che fa già
`gtk_window_present`.

```bash
env GDK_BACKEND=x11 ~/BrainiacPlus/build/linux/x64/release/bundle/brainiac_plus
```

## Vedere il risultato

L'app gira come client XWayland (il launcher ci mette `env GDK_BACKEND=x11`),
quindi si cattura per finestra:

```bash
W=$(xdotool search --onlyvisible --class brainiac | head -1)
xwd -id $W -out /tmp/w.xwd && ffmpeg -loglevel error -y -i /tmp/w.xwd /tmp/w.png
```

`--onlyvisible` serve: la ricerca semplice restituisce anche una finestra
fantoccio 10×10, e `xwd` su quella fallisce con `BadMatch`. Catturare il
**root** X11 non serve a niente: Mutter non ci dipinge le finestre XWayland e
l'immagine viene nera.

## Chi può scrivere qui

Chiunque possa scrivere nella cartella dati dell'app ne guida l'interfaccia. È
lo stesso confine di fiducia della buca MCP, che può già accodare task
all'agente: quella cartella è dell'utente, e chi ci scrive è già dentro.
