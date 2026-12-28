import 'package:brainiac_plus/core/google/google_remote_mcp.dart';

/// Answers of the servers Google keeps online, with the fields their
/// `tools/list` describes. Names, places and figures are invented: signed-in
/// calls were never recorded.
typedef HostedAnswer = ({
  GoogleRemoteService service,
  String tool,
  Map<String, Object?> args,
  Map<String, Object?> json,
});

const HostedAnswer colabRun = (
  service: GoogleRemoteService.colab,
  tool: 'execute_code',
  args: {'code': 'modello.fit()'},
  json: {
    'stdout': 'epoch 1  loss 0.812\nepoch 2  loss 0.467\nepoch 3  loss 0.301\n',
    'executionError': {
      'name': 'NameError',
      'value': "name 'modello' is not defined",
    },
  },
);

const HostedAnswer colabRuntimes = (
  service: GoogleRemoteService.colab,
  tool: 'list_runtimes',
  args: {},
  json: {
    'runtimes': [
      {
        'name': 'runtimes/r-1',
        'runtimeSpec': {'variant': 'VARIANT_GPU', 'accelerator': 'T4'},
        'connectionInfo': {'token': 'segreto'},
      },
    ],
  },
);

const HostedAnswer notebookAnswer = (
  service: GoogleRemoteService.notebook,
  tool: 'ask_notebook',
  args: {'name': 'notebooks/nb-1', 'query': 'Quando si apre?'},
  json: {
    'answer': 'Il cantiere apre a marzo.',
    'groundingMetadata': {
      'groundingChunks': [
        {
          'sourceReference': {
            'source': 'notebooks/nb-1/sources/s1',
            'displayName': 'Programma dei lavori.pdf',
          },
        },
        {
          'sourceReference': {
            'source': 'notebooks/nb-1/sources/s2',
            'displayName': 'Avviso del comune',
            'originalUrl': 'https://comune.example.org/avviso',
          },
        },
        {
          'sourceReference': {
            'source': 'notebooks/nb-1/sources/s1',
            'displayName': 'Programma dei lavori.pdf',
          },
        },
      ],
    },
  },
);

const HostedAnswer notebookList = (
  service: GoogleRemoteService.notebook,
  tool: 'list_notebooks',
  args: {},
  json: {
    'notebooks': [
      {'name': 'notebooks/nb-1', 'displayName': 'Cantiere'},
      {'name': 'notebooks/nb-2', 'displayName': 'Appunti'},
    ],
    'nextPageToken': '2',
  },
);

const HostedAnswer notebookSource = (
  service: GoogleRemoteService.notebook,
  tool: 'create_source',
  args: {'parent': 'notebooks/nb-1'},
  json: {
    'name': 'notebooks/nb-1/sources/s2',
    'displayName': 'Avviso del comune',
    'originalUrl': 'https://comune.example.org/avviso',
    'state': 'PROCESSING',
  },
);

const HostedAnswer mapsPlaces = (
  service: GoogleRemoteService.maps,
  tool: 'search_places',
  args: {'textQuery': 'trattoria a Milano'},
  json: {
    'summary':
        '**Trattoria Esempio** è una cucina tipica con tavoli all’aperto [0].\n'
        '**Osteria Prova** ha piatti di pesce ed è aperta la domenica [1].',
    'places': [
      {
        'googleMapsLinks': {
          'placeUrl': 'https://maps.google.com/?cid=1',
          'directionsUrl': 'https://www.google.com/maps/dir//1',
        },
      },
      {
        'googleMapsLinks': {'placeUrl': 'https://maps.google.com/?cid=2'},
      },
    ],
  },
);

const HostedAnswer mapsRoute = (
  service: GoogleRemoteService.maps,
  tool: 'compute_routes',
  args: {
    'origin': {'address': 'Milano'},
    'destination': {'address': 'Torino'},
    'travelMode': 'DRIVE',
  },
  json: {
    'routes': [
      {'distanceMeters': 143200, 'duration': '6120s'},
      {'distanceMeters': 151000, 'duration': '6900s'},
    ],
  },
);

const HostedAnswer mapsWeather = (
  service: GoogleRemoteService.maps,
  tool: 'lookup_weather',
  args: {
    'location': {'address': 'Milano'},
  },
  json: {
    'temperature': {'degrees': 8.4, 'unit': 'CELSIUS'},
    'feelsLikeTemperature': {'degrees': 6.1, 'unit': 'CELSIUS'},
    'weatherCondition': {
      'description': {'text': 'Pioggia debole'},
    },
    'relativeHumidity': 81,
    'wind': {
      'speed': {'value': 12, 'unit': 'KILOMETERS_PER_HOUR'},
    },
    'precipitation': {
      'probability': {'percent': 70},
    },
  },
);

const HostedAnswer analyticsReport = (
  service: GoogleRemoteService.analytics,
  tool: 'run_report',
  args: {},
  json: {
    'dimensionHeaders': [
      {'name': 'country'},
    ],
    'metricHeaders': [
      {'name': 'activeUsers'},
    ],
    'rowCount': 9,
    'rows': [
      {
        'dimensionValues': [
          {'value': 'Italy'},
        ],
        'metricValues': [
          {'value': '812'},
        ],
      },
      {
        'dimensionValues': [
          {'value': 'Spain'},
        ],
        'metricValues': [
          {'value': '304'},
        ],
      },
      {
        'dimensionValues': [
          {'value': 'Brazil'},
        ],
        'metricValues': [
          {'value': '151'},
        ],
      },
      {
        'dimensionValues': [
          {'value': 'Germany'},
        ],
        'metricValues': [
          {'value': '96'},
        ],
      },
      {
        'dimensionValues': [
          {'value': 'France'},
        ],
        'metricValues': [
          {'value': '40'},
        ],
      },
    ],
  },
);

const HostedAnswer bigQueryRows = (
  service: GoogleRemoteService.bigquery,
  tool: 'execute_sql_readonly',
  args: {},
  json: {
    'schema': {
      'fields': [
        {'name': 'mese', 'type': 'STRING'},
        {'name': 'ordini', 'type': 'INTEGER'},
        {'name': 'incasso', 'type': 'FLOAT'},
      ],
    },
    'totalRows': '3',
    'rows': [
      {'mese': 'ottobre', 'ordini': '41', 'incasso': '1210.5'},
      {'mese': 'novembre', 'ordini': '58', 'incasso': '1904.0'},
      {'mese': 'dicembre', 'ordini': '77', 'incasso': '2630.25'},
    ],
  },
);

const HostedAnswer storageObjects = (
  service: GoogleRemoteService.cloudStorage,
  tool: 'list_objects',
  args: {'bucketName': 'esempio'},
  json: {
    'prefixes': ['foto/'],
    'objects': [
      {
        'objectName': 'copertina.png',
        'contentType': 'image/png',
        'size': '184320',
        'timeLastModified': '2026-12-20T09:30:00Z',
      },
    ],
  },
);

const HostedAnswer cloudRunServices = (
  service: GoogleRemoteService.cloudRun,
  tool: 'list_services',
  args: {},
  json: {
    'services': [
      {
        'name': 'projects/p/locations/europe-west8/services/negozio',
        'uri': 'https://negozio-example.run.app',
      },
    ],
  },
);

const HostedAnswer developerDocs = (
  service: GoogleRemoteService.developerDocs,
  tool: 'search_documents',
  args: {'query': 'hot reload'},
  json: {
    'results': [
      {
        'parent': 'documents/docs.flutter.dev/tools/hot-reload',
        'content': '# Hot reload\nHow to use it.',
      },
      {
        'parent': 'documents/docs.flutter.dev/tools/hot-reload',
        'content': 'Another part of the same page.',
      },
      {'parent': 'documents/flutter.dev.example.org/x', 'content': 'Altro'},
    ],
  },
);

const hostedAnswers = [
  notebookAnswer,
  notebookList,
  notebookSource,
  colabRun,
  colabRuntimes,
  mapsPlaces,
  mapsRoute,
  mapsWeather,
  analyticsReport,
  bigQueryRows,
  storageObjects,
  cloudRunServices,
  developerDocs,
];
