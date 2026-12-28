import 'dart:convert';
import 'dart:io';

/// `models.get` com'è nella fixture del protocollo, la stessa che legge
/// l'iPhone.
Map<String, Object?> modelsFixtureFile() =>
    jsonDecode(
          File(
            'mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/'
            'session_models_get.json',
          ).readAsStringSync(),
        )
        as Map<String, Object?>;

Map<String, Object?> modelsFixture() => {
  ...(modelsFixtureFile()['message'] as Map)['result'] as Map<String, Object?>,
};
