/// Pagine di prova lette dai due motori (Playwright MCP 0.0.83 e Chrome
/// DevTools MCP 1.13.0, Chrome senza finestra, 2026-11-22; accorciate): un
/// riquadro (iframe) di un altro sito con un pulsante «Conferma ordine»
/// uguale a quello del negozio, e un modulo d'accesso con due password.
library;

const kPwFramesSnapshot = '''
### Page
- Page URL: http://127.0.0.1:34277/p
- Page Title: Negozio
### Snapshot
```yaml
- generic [ref=e1]:
  - form "Ordine" [ref=e2]:
    - button "Conferma ordine" [ref=e10]
  - iframe [ref=e11]:
    - generic [ref=f1e1]:
      - link "Vinci" [ref=f1e2] [cursor=pointer]:
        - /url: "#z"
      - button "Conferma ordine" [ref=f1e3]
```''';

const kDtFramesTree = <String, dynamic>{
  'id': '1_0',
  'role': 'RootWebArea',
  'name': 'Negozio',
  'url': 'http://127.0.0.1:44915/p',
  'children': [
    {
      'id': '1_1',
      'role': 'form',
      'name': 'Ordine',
      'children': [
        {'id': '1_12', 'role': 'button', 'name': 'Conferma ordine'},
      ],
    },
    {
      'id': '1_13',
      'role': 'Iframe',
      'name': 'pubblicita',
      'children': [
        {
          'id': '1_14',
          'role': 'RootWebArea',
          'name': 'Annuncio',
          'url': 'http://ad.test:44915/ad',
          'children': [
            {
              'id': '1_15',
              'role': 'link',
              'name': 'Vinci',
              'url': 'http://ad.test:44915/ad#z',
            },
            {'id': '1_17', 'role': 'button', 'name': 'Conferma ordine'},
          ],
        },
      ],
    },
  ],
};

const kDtFramesText = '''
## Latest page snapshot
uid=1_0 RootWebArea "Negozio" url="http://127.0.0.1:44915/p"
  uid=1_1 form "Ordine"
    uid=1_12 button "Conferma ordine"
  uid=1_13 Iframe "pubblicita"
    uid=1_14 RootWebArea "Annuncio" url="http://ad.test:44915/ad"
      uid=1_15 link "Vinci" url="http://ad.test:44915/ad#z"
      uid=1_17 button "Conferma ordine"
''';

/// Il modulo d'accesso come lo scrive Playwright: la password piena arriva in
/// chiaro dopo i due punti, quella vuota non ha valore.
const kPwLoginSnapshot = '''
### Page
- Page URL: http://127.0.0.1:34277/l
- Page Title: Accedi
### Snapshot
```yaml
- form "Accesso" [ref=e2]:
  - textbox "Utente" [ref=e3]: mario
  - textbox "Chiave" [ref=e4]: Segreto-123
  - textbox "Nuova" [ref=e5]
  - button "Entra" [ref=e10]
```''';

/// Lo stesso modulo nell'albero di Chrome DevTools: Chrome mostra già la
/// password piena a pallini.
const kDtLoginTree = <String, dynamic>{
  'id': '1_0',
  'role': 'RootWebArea',
  'name': 'Accedi',
  'url': 'http://127.0.0.1:44915/l',
  'children': [
    {
      'id': '1_1',
      'role': 'form',
      'name': 'Accesso',
      'children': [
        {'id': '1_2', 'role': 'textbox', 'name': 'Utente', 'value': 'mario'},
        {
          'id': '1_3',
          'role': 'textbox',
          'name': 'Chiave',
          'value': '•••••••••••',
        },
        {'id': '1_4', 'role': 'textbox', 'name': 'Nuova'},
        {'id': '1_12', 'role': 'button', 'name': 'Entra'},
      ],
    },
  ],
};

/// Caselle, interruttori, un menu a tendina, un cursore e una casella di
/// ricerca con suggerimenti, nell'albero di Chrome DevTools.
const kDtChoicesTree = <String, dynamic>{
  'id': '1_0',
  'role': 'RootWebArea',
  'name': 'Prova',
  'url': 'http://127.0.0.1:44915/p',
  'children': [
    {
      'id': '1_1',
      'role': 'form',
      'name': 'Accesso',
      'children': [
        {
          'id': '1_5',
          'role': 'combobox',
          'name': 'Piano',
          'expandable': true,
          'haspopup': 'menu',
          'value': 'Base',
          'children': [
            {
              'id': '1_6',
              'role': 'option',
              'name': 'Base',
              'selectable': true,
              'selected': true,
              'value': 'Base',
            },
            {
              'id': '1_7',
              'role': 'option',
              'name': 'Premium',
              'selectable': true,
              'value': 'Premium',
            },
          ],
        },
        {'id': '1_8', 'role': 'checkbox', 'name': 'Termini'},
        {'id': '1_9', 'role': 'switch', 'name': 'Addebito'},
        {
          'id': '1_10',
          'role': 'slider',
          'name': 'Importo',
          'value': '50',
          'valuemax': 100,
          'valuemin': 0,
        },
        {
          'id': '1_11',
          'role': 'combobox',
          'name': 'Cerca',
          'expandable': true,
          'haspopup': 'listbox',
        },
        {'id': '1_12', 'role': 'button', 'name': 'Entra'},
      ],
    },
  ],
};

/// Una pagina di bonifico con un campo IBAN e un riquadro di un altro sito,
/// nell'albero di Chrome DevTools. [iban] è il valore del campo.
Map<String, dynamic> dtTransferTree({String iban = ''}) => {
  'id': '1_0',
  'role': 'RootWebArea',
  'name': 'Bonifico',
  'url': 'http://127.0.0.1:44915/b',
  'children': [
    {
      'id': '1_2',
      'role': 'textbox',
      'name': 'IBAN',
      if (iban.isNotEmpty) 'value': iban,
    },
    {
      'id': '1_3',
      'role': 'Iframe',
      'children': [
        {
          'id': '1_4',
          'role': 'RootWebArea',
          'url': 'http://ad.test:44915/ad',
          'children': [
            {'id': '1_6', 'role': 'textbox', 'name': ''},
          ],
        },
      ],
    },
  ],
};
