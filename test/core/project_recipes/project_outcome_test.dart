import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/project_recipes/app_type.dart';
import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/core/widgets/outcomes/outcome_words.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/dashboard/services/project_architect.dart'
    show offeredRecipes;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every id is its own, and can be a key', () {
    final ids = [for (final o in projectOutcomes) o.id];
    expect(ids.toSet(), hasLength(ids.length));
    for (final id in ids) {
      expect(id, matches(RegExp(r'^[a-z0-9]+(-[a-z0-9]+)*$')));
      expect(outcomeById(id)!.id, id);
    }
    expect(outcomeById('nope'), isNull);
    expect(outcomeById(null), isNull);
  });

  test('each is made with a recipe of its type that is offered', () {
    for (final o in projectOutcomes) {
      if (o.recipeId != null) {
        expect(recipeById(o.recipeId!), isNotNull, reason: o.id);
      }
      expect(o.recipe.type, o.type, reason: o.id);
      expect(offeredRecipes, contains(o.recipe), reason: o.id);
    }
  });

  test('every kind of project has one: nothing the app can make is left '
      'out of the gallery', () {
    for (final t in AppType.values) {
      if (defaultRecipeFor(t) == null) continue;
      expect(outcomeForType(t)?.type, t, reason: t.name);
    }
    for (final r in recipesFor(AppType.creative)) {
      expect(outcomeForRecipe(r)?.recipeId, r.id, reason: r.id);
    }
  });

  test('the apps to link are apps of the suite', () {
    final suite = {for (final a in craftSuite) a.id};
    for (final o in projectOutcomes) {
      expect(suite, containsAll(o.craftApps), reason: o.id);
    }
  });

  test('each choice starts on one of its options', () {
    for (final o in projectOutcomes) {
      for (final c in o.choices) {
        expect(c.options, contains(c.initial), reason: '${o.id} ${c.id}');
        expect(o.defaults[c.id], c.initial.id);
        expect(
          {for (final v in c.options) v.id},
          hasLength(c.options.length),
          reason: '${o.id} ${c.id}',
        );
      }
    }
    final reel = outcomeById('reel')!;
    expect(reel.aspectOf(reel.defaults), 9 / 16);
    expect(reel.aspectOf({'format': '4x5'}), 4 / 5);
    // An option another version had: back to the first.
    expect(reel.aspectOf({'format': '21x9'}), 9 / 16);
  });

  group('the words point to the right card', () {
    List<String> rank(String text) => [
      for (final o in rankOutcomes(
        text,
        words: (o) => o.searchWordsIn(italianL10n),
      ))
        o.id,
    ];

    for (final MapEntry(:key, :value) in const {
      'un reel su come faccio il pane in casa': 'reel',
      'un sito per la mia pasticceria': 'site',
      'un bot Telegram che mi ricorda le bollette': 'telegram-bot',
      'una app flutter per le ricette': 'phone-app',
      'voglio fare un logo per il forno': 'logo',
      'una ninna nanna per mia figlia': 'music',
      'un preventivo per il bagno': 'quote',
      'un gioco di gatti': 'game',
      // What is named first is what is wanted.
      'un video per YouTube sul mio sito': 'vlog',
      'un sito con un video': 'site',
    }.entries) {
      test('«$key» → $value', () => expect(rank(key).first, value));
    }

    test('while it is being typed, by its beginning', () {
      expect(rank('un podc').first, 'podcast');
      expect(rank('un po'), isEmpty);
    });

    test('a word that names a whole shelf brings its other cards after', () {
      final video = rank('un video per il forno');
      expect(video.first, 'vlog');
      expect(video, containsAll(['reel', 'spot', 'tutorial']));
      // One thing said by its name does not.
      expect(rank('un reel per il forno'), ['reel']);
    });

    test('nothing that says it: no card', () {
      expect(rank(''), isEmpty);
      expect(rank('qualcosa per domani'), isEmpty);
    });

    test('a card answers to its own name, in every language', () {
      for (final locale in AppLocalizations.supportedLocales) {
        final t = lookupAppLocalizations(locale);
        for (final o in projectOutcomes) {
          expect(
            rankOutcomes(o.labelIn(t), words: (o) => o.searchWordsIn(t)),
            contains(o),
            reason: '$locale ${o.id}: ${o.labelIn(t)}',
          );
        }
      }
    });
  });

  test('from a recipe: what was said chooses, else the plain one', () {
    final custom = recipeById('creative.custom')!;
    expect(outcomeForRecipe(custom)!.id, 'free');
    expect(outcomeForRecipe(custom, said: 'un podcast')!.id, 'podcast');
    // A stack of a type is that type's card, whichever stack it is.
    expect(outcomeForRecipe(recipeById('api.axum')!)!.id, 'api');
  });

  test('what a project is: as written, else only when it is no guess', () {
    expect(outcomeOfProject(outcome: 'post', recipe: 'x')!.id, 'post');
    expect(outcomeOfProject(recipe: 'creative.custom')!.id, 'free');
    expect(outcomeOfProject(recipe: 'bot.telegram')?.type, AppType.bot);
    // Reel, spot, tutorial, vlog: the recipe does not say which.
    expect(outcomeOfProject(recipe: 'creative.video'), isNull);
    expect(outcomeOfProject(recipe: 'adopted.gradle'), isNull);
    expect(outcomeOfProject(outcome: 'mai-visto', recipe: 'nessuna'), isNull);
  });

  test('every word is there in every language', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final t = lookupAppLocalizations(locale);
      for (final o in projectOutcomes) {
        final why = '$locale ${o.id}';
        expect(o.labelIn(t).trim(), isNotEmpty, reason: why);
        expect(o.blurbIn(t).trim(), isNotEmpty, reason: why);
        expect(o.hintIn(t).trim(), isNotEmpty, reason: why);
        expect(o.firstRequestsIn(t), hasLength(3), reason: why);
        if (o.creative) {
          expect(o.pointsIn(t), isNotEmpty, reason: why);
          expect(o.deliveryIn(t).trim(), isNotEmpty, reason: why);
        }
        for (final c in o.choices) {
          expect(c.labelIn(t).trim(), isNotEmpty, reason: why);
          for (final v in c.options) {
            expect(v.labelIn(t, c).trim(), isNotEmpty, reason: '$why ${v.id}');
          }
        }
      }
      for (final g in OutcomeGroup.values) {
        expect(g.labelIn(t).trim(), isNotEmpty, reason: '$locale ${g.name}');
      }
    }
  });

  test('the catalogue\'s own words are the Italian ones', () {
    for (final o in projectOutcomes) {
      expect(o.labelIn(italianL10n), o.label);
      expect(o.blurbIn(italianL10n), o.blurb);
    }
  });
}
