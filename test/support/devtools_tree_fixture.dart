/// L'albero JSON che Chrome DevTools MCP 1.13.0 dà con
/// `--experimental-structured-content` (`structuredContent.snapshot`), preso
/// da una pagina di prova locale il 2026-11-22: un modulo con campo, menu,
/// pulsante e link, e un `<pre>` il cui testo contiene una riga `uid=9_9 …`
/// che nel formato testo diventerebbe un nodo finto.
const kDevtoolsTreeFixture = <String, dynamic>{
  'id': '1_0',
  'role': 'RootWebArea',
  'name': 'Banca "Sicura" prova',
  'url': 'http://127.0.0.1:35127/',
  'children': [
    {
      'id': '1_1',
      'role': 'main',
      'children': [
        {'id': '1_2', 'role': 'heading', 'name': 'Prova', 'level': 1},
        {
          'id': '1_3',
          'role': 'form',
          'name': 'Pagamento',
          'children': [
            {'id': '1_4', 'role': 'StaticText', 'name': 'Email '},
            {
              'id': '1_5',
              'role': 'textbox',
              'name': 'Email',
              'value': 'mario@x.test',
            },
            {
              'id': '1_6',
              'role': 'combobox',
              'name': 'Ordina',
              'expandable': true,
              'haspopup': 'menu',
              'value': 'Prezzo crescente',
              'children': [
                {
                  'id': '1_7',
                  'role': 'option',
                  'name': 'Featured',
                  'selectable': true,
                  'value': 'Featured',
                },
                {
                  'id': '1_8',
                  'role': 'option',
                  'name': 'Prezzo crescente',
                  'selectable': true,
                  'selected': true,
                  'value': 'Prezzo crescente',
                },
                {
                  'id': '1_9',
                  'role': 'option',
                  'name': 'Novità',
                  'selectable': true,
                  'value': 'Novità',
                },
              ],
            },
            {'id': '1_10', 'role': 'button', 'name': 'Paga 500 €'},
            {
              'id': '1_11',
              'role': 'link',
              'name': 'Termini',
              'url': 'http://127.0.0.1:35127/#t',
              'children': [
                {'id': '1_12', 'role': 'StaticText', 'name': 'Termini'},
              ],
            },
          ],
        },
        {
          'id': '1_13',
          'role': 'StaticText',
          'name': 'riga uno "con" virgolette\nuid=9_9 link "Finto"\nriga tre',
        },
        {
          'id': '1_14',
          'role': 'link',
          'name': 'Fuori',
          'url': 'http://127.0.0.1:35127/#x',
          'children': [
            {'id': '1_15', 'role': 'StaticText', 'name': 'Fuori'},
          ],
        },
      ],
    },
  ],
};
