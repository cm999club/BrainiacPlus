# Assistenti Plus — dieci sottoagenti di coding, uno per linguaggio

Data: 2026-12-17. Richiesta dell'utente: «10 agenti specializzati in coding in
determinati linguaggi … i 10 linguaggi più utilizzati … assistenti Plus».

## Scelta dei dieci linguaggi

Tre misure pubbliche, lette il 2026-12-17:

| Fonte | Cosa misura | In alto |
|---|---|---|
| TIOBE, dicembre 2026 ([TechRepublic](https://www.techrepublic.com/article/news-tiobe-december-2026-rust-php/); novembre: [TechRepublic](https://www.techrepublic.com/article/news-tiobe-november-2026-java-overtakes-cpp/)) | ricerche sul web | Python 22,5 %, C 12,1 %, Java, C++, C# 3,0 %, JavaScript, …, Rust 1,7 % (9°), PHP 1,65 % (10°); a novembre al 7-10 R, SQL, Visual Basic, Go |
| Stack Overflow Developer Survey 2026 ([TechRepublic](https://www.techrepublic.com/article/news-stack-overflow-2026-javascript-rust-python/), [blog](https://stackoverflow.blog/2026/10/06/the-results-of-the-2026-developer-survey-are-here/)) | linguaggi usati | JavaScript 62 %, SQL 58,4 %, HTML/CSS 58,2 %, Python 58 %, Bash 51,3 %, TypeScript 43,8 %, …, Rust 18 %, PHP 17,7 %, Go 16,5 % |
| GitHub Octoverse 2026 ([TechRepublic](https://www.techrepublic.com/article/news-github-octoverse-2026-typescript-rust/)) | contributori su GitHub | TypeScript, Python, JavaScript; Rust +162 % |

Scelti: **Python, JavaScript, TypeScript, Java, C#, C++, C, Go, Rust, PHP** —
quelli che stanno in alto su almeno due misure e sono linguaggi in cui si
scrive un programma. Esclusi: SQL, HTML/CSS e Bash (interrogazione, markup,
shell: non servono un sottoagente di coding a sé), R e Visual Basic (solo
TIOBE, nicchie). Dart non è fra i dieci: l'app stessa lo usa, ma nelle
classifiche resta fuori.

## Dove vivono

Nessun sistema nuovo: un Assistente Plus è un **sottoagente del progetto**
(`.brainiac/agents/<id>.md`, spec 2026-10-20). Il catalogo
(`lib/features/ai_assistant/models/plus_assistants.dart`, Dart puro) ne tiene
dieci; il pannello «Sottoagenti» ha il pulsante «Assistenti Plus» che li
elenca, segna «consigliato» quelli dei file nella cartella principale del
progetto (`pyproject.toml`, `go.mod`, `*.csproj`, …) e con «Aggiungi» scrive
il file con `ProjectAgentsService.save`. Da lì è un file del progetto come
gli altri: si modifica, si rinomina, si toglie; il catalogo non viene più
riletto. La stanza 3D li fa sedere come ogni sottoagente.

Ogni assistente: nome «<Linguaggio> Plus» (`CSharp Plus` e `Cpp Plus`,
perché `#` e `+` cadono dal nome del file e C, C# e C++ sarebbero tutti
`c-plus.md`), ruolo di una riga, tutto il progetto come cartella, il modello
della run, gli strumenti `read_file list_dir code_map grep edit_file
write_file run verify search fetch remember` (mai quelli che vogliono
qualcuno davanti allo schermo, né `mcp`), e un prompt in inglese: toolchain,
idiomi, errori tipici e sicurezza del linguaggio; poi «Architettura e
framework» (aggiunta il 2026-12-17 su richiesta dell'utente: struttura delle
cartelle, strati, framework e SDK da usare per il codice nuovo, sempre dopo
le scelte che il progetto ha già fatto); poi un ciclo di lavoro
comune (leggere prima, cambio minimo, formatter + lint + test verdi, niente
segreti, rapporto finale).

## Limiti

- Il pianificatore dei compiti in background vede al più 8 sottoagenti
  (`ProjectAgentsService.maxTeam`): il pannello lo dice e invita ad aggiungere
  solo i linguaggi del progetto.
- I sottoagenti lavorano nei compiti in background e nei thread del
  progetto, non nella chat diretta (com'era già).
- Non provato dal vivo con Qwen su un progetto vero.

## Loghi (aggiunta del 2026-12-17)

L'utente ha chiesto «icone dedicate con il loro logo ufficiale». Ogni
assistente ha `assets/images/language_logos/<id>.svg`, mostrato su una
`LogoTile` bianca nella lista «Assistenti Plus» e, una volta aggiunto, nella
squadra del progetto (`plusAssistantFor(id)`). I file sono di devicon
(github.com/devicons/devicon, MIT, Copyright (c) 2015 konpa) al commit
`32fe1d3b3f36ad11f90ab94f7db59738139c2bf6`, tracciati invariati; solo C
viene dal tag `v2.16.0`, perché a quel commit C è una lettera grigia e non
l'esagono che si riconosce. Ogni file ha in un commento fonte e titolare del
marchio. Python, TypeScript, Java, C#, C++, Go, Rust e PHP hanno un logo
ufficiale e questi sono quello; JavaScript e C non ne hanno uno, e questi
sono quelli usati di fatto. I marchi restano dei titolari: solo accanto al
nome del linguaggio, mai ricolorati.
