import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/image_engine/comfy_templates.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/recipe_state.dart';
import 'package:flutter_test/flutter_test.dart';

import '../model_catalog/machine_fixtures.dart';

/// A real reply of ComfyUI 0.46.0 (templates 0.11.114), trimmed, from
/// `test/fixtures/image_engine/`. Hand-made in them, and named so: the
/// template `video_hand_made_needs_comfy_0_99` and the subgraph nested in
/// Z-Image Turbo's subgraph.
String _fixture(String name) =>
    File('test/fixtures/image_engine/$name').readAsStringSync();

final _index = parseTemplatesIndex(_fixture('templates_index_min.json'));
final _z = parseTemplateWorkflow(_fixture('template_z_image_turbo.json'))!;
final _wan = parseTemplateWorkflow(_fixture('template_wan22_5b.json'))!;
final _facts = parseObjectInfo(_fixture('object_info_min.json'))!;

ComfyTemplate _template(String name) =>
    _index.templates.singleWhere((t) => t.name == name);

/// [name] from the index, with the files and the nodes of [workflow].
ComfyTemplate _read(
  String name,
  ({List<TemplateFile> files, Set<String> nodeTypes}) workflow,
) => _template(
  name,
).copyWithWorkflow(files: workflow.files, nodeTypes: workflow.nodeTypes);

IndexedFile _f(String path, int bytes) {
  final slash = path.indexOf('/');
  return IndexedFile(
    folder: path.substring(0, slash),
    relPath: path.substring(slash + 1),
    bytes: bytes,
  );
}

Map<String, Object?> _model(String name, String directory) => {
  'name': name,
  'directory': directory,
  'url': 'https://huggingface.co/o/r/resolve/main/$name',
};

const _outer = '7a1f2b3c-4d5e-4f60-8a9b-0c1d2e3f4a5b';
const _inner = 'b5a4f3e2-d1c0-4b9a-8f7e-6d5c4b3a2f10';

void main() {
  group('parseTemplatesIndex', () {
    test('reads every template of the 12 categories', () {
      expect(_index.skipped, 0);
      final counts = <String, int>{};
      for (final t in _index.templates) {
        counts[t.category] = (counts[t.category] ?? 0) + 1;
      }
      expect(counts, {
        'Image': 3,
        'Image Tools': 2,
        'Video': 3,
        'Video Tools': 2,
        'Audio': 2,
        '3D Model': 2,
        'Vector': 2,
        'LLM': 2,
        'Node Basics': 2,
        'Product & Ads': 2,
        'Character & Fashion': 2,
        'Brand & Design': 2,
      });
    });

    test('a template keeps its category, tags, size, usage and date', () {
      final z = _template('image_z_image_turbo');
      expect(z.title, 'Z-Image-Turbo: Text to Image');
      expect(z.description, startsWith('An Efficient Image Generation'));
      expect(z.category, 'Image');
      expect(z.tags, ['Image', 'Text to Image']);
      expect(z.models, ['Z-Image-Turbo']);
      expect(z.mediaType, 'image');
      expect(z.sizeBytes, 20830591386);
      expect(z.usage, 14088);
      expect(z.date, DateTime(2025, 11, 27));
      expect(z.openSource, isTrue);
      expect(z.minComfy, '0.11.0');
      // The index names no file and no node: its workflow does, once read.
      expect(z.workflowRead, isFalse);
      expect(z.files, isEmpty);
      expect(z.nodeTypes, isEmpty);

      final wan = _template('video_wan2_2_5B_ti2v');
      expect(wan.title, 'Wan 2.2 5B Video Generation');
      expect(wan.category, 'Video');
      expect(wan.tags, ['Text to Video', 'Video']);
      expect(wan.models, ['Wan2.2', 'Wan']);
      expect(wan.sizeBytes, 18146236826);
      expect(wan.usage, 386);
      expect(wan.date, DateTime(2025, 7, 29));
      expect(wan.minComfy, '0.3.46');
    });

    test('what a template does not say stays unknown', () {
      // No openSource: neither open nor closed.
      expect(_template('video_wan2_2_5B_ti2v').openSource, isNull);
      expect(_template('api_ideogram_v4_6_t2i').openSource, isFalse);
      // No size.
      expect(_template('image_qwen_image_layered_control').sizeBytes, isNull);
      expect(_template('video_hand_made_needs_comfy_0_99').minComfy, '0.99.0');
    });

    test('a template without a name is skipped and counted', () {
      final r = parseTemplatesIndex(
        jsonEncode([
          {
            'title': 'Image',
            'templates': [
              {'title': 'No name'},
              {'name': '', 'title': 'An empty name'},
              {'name': 42},
              'not a template',
              {'name': 'image_ok', 'title': 'OK'},
            ],
          },
        ]),
      );
      expect([for (final t in r.templates) t.name], ['image_ok']);
      expect(r.skipped, 4);
    });

    test('unknown fields, odd values and odd shapes never throw', () {
      final r = parseTemplatesIndex(
        jsonEncode([
          {
            'title': 'Image',
            'templates': {'name': 'not a list'},
          },
          {'title': 'Audio'},
          'a category that is a string',
          {
            'title': 'Video',
            'futureField': 1,
            'templates': [
              {
                'name': 'video_odd',
                'futureField': {
                  'nested': [1, 2, 3],
                },
                'title': null,
                'tags': 'Video',
                'models': ['Wan', 7, null],
                'size': '18 GB',
                'usage': -3,
                'date': '2025-02-30',
                'openSource': 'yes',
                'minComfyUIVersion': 46,
              },
            ],
          },
        ]),
      );
      final odd = r.templates.single;
      expect(odd.name, 'video_odd');
      expect(odd.category, 'Video');
      expect(odd.title, 'video_odd');
      expect(odd.description, '');
      expect(odd.tags, isEmpty);
      expect(odd.models, ['Wan']);
      expect(odd.sizeBytes, isNull);
      expect(odd.usage, 0);
      expect(odd.date, isNull);
      expect(odd.openSource, isNull);
      expect(odd.minComfy, isNull);
      // The category whose templates are no list, the one without them,
      // and the string.
      expect(r.skipped, 3);
    });

    test('a reply that is not an index', () {
      for (final body in [
        '',
        'Internal Server Error',
        '{"templates": []}',
        'null',
      ]) {
        final r = parseTemplatesIndex(body);
        expect(r.templates, isEmpty, reason: body);
        expect(r.skipped, 1, reason: body);
      }
      final empty = parseTemplatesIndex('[]');
      expect(empty.templates, isEmpty);
      expect(empty.skipped, 0);
    });

    test('copyWithWorkflow keeps what the index said', () {
      final z = _read('image_z_image_turbo', _z);
      expect(z.name, 'image_z_image_turbo');
      expect(z.title, 'Z-Image-Turbo: Text to Image');
      expect(z.category, 'Image');
      expect(z.tags, ['Image', 'Text to Image']);
      expect(z.sizeBytes, 20830591386);
      expect(z.usage, 14088);
      expect(z.date, DateTime(2025, 11, 27));
      expect(z.openSource, isTrue);
      expect(z.minComfy, '0.11.0');
      expect(z.workflowRead, isTrue);
      expect(z.files, same(_z.files));
      expect(z.nodeTypes, same(_z.nodeTypes));
    });
  });

  group('parseTemplateWorkflow', () {
    test('Z-Image Turbo declares its three files, from Hugging Face', () {
      expect(
        [for (final f in _z.files) (f.directory, f.name)],
        [
          ('text_encoders', 'qwen_3_4b.safetensors'),
          ('vae', 'ae.safetensors'),
          ('diffusion_models', 'z_image_turbo_bf16.safetensors'),
        ],
      );
      for (final f in _z.files) {
        expect(f.repo, 'Comfy-Org/z_image_turbo', reason: f.name);
        expect(f.revision, 'main', reason: f.name);
        expect(f.downloadable, isTrue, reason: f.name);
        // A workflow says no size: Hugging Face does, later.
        expect(f.bytes, isNull, reason: f.name);
      }
      final encoder = _z.files.first;
      expect(
        encoder.url,
        'https://huggingface.co/Comfy-Org/z_image_turbo/resolve/main/'
        'split_files/text_encoders/qwen_3_4b.safetensors',
      );
      expect(
        encoder.repoPath,
        'split_files/text_encoders/qwen_3_4b.safetensors',
      );
    });

    test('its node types are the real ones', () {
      expect(_z.nodeTypes, {
        'SaveImage',
        'CLIPLoader',
        'VAELoader',
        'ConditioningZeroOut',
        'VAEDecode',
        'UNETLoader',
        'CLIPTextEncode',
        'EmptySD3LatentImage',
        'ModelSamplingAuraFlow',
        'KSampler',
        // From the subgraph nested in the subgraph.
        'ImageScaleBy',
      });
      // Not the note, not the two subgraph instances.
      final uuid = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      );
      expect(_z.nodeTypes.where(uuid.hasMatch), isEmpty);
      expect(_z.nodeTypes, isNot(contains('MarkdownNote')));
    });

    test('Wan 2.2 5B: three files from two repositories', () {
      expect(
        [for (final f in _wan.files) (f.directory, f.name, f.repo)],
        [
          (
            'diffusion_models',
            'wan2.2_ti2v_5B_fp16.safetensors',
            'Comfy-Org/Wan_2.2_ComfyUI_Repackaged',
          ),
          (
            'text_encoders',
            'umt5_xxl_fp8_e4m3fn_scaled.safetensors',
            'Comfy-Org/Wan_2.1_ComfyUI_repackaged',
          ),
          (
            'vae',
            'wan2.2_vae.safetensors',
            'Comfy-Org/Wan_2.2_ComfyUI_Repackaged',
          ),
        ],
      );
      expect(_wan.files.every((f) => f.downloadable), isTrue);
      // LoadImage is bypassed in the workflow: it still has to exist.
      expect(_wan.nodeTypes, {
        'UNETLoader',
        'CLIPLoader',
        'VAELoader',
        'VAEDecode',
        'CreateVideo',
        'SaveVideo',
        'Wan22ImageToVideoLatent',
        'LoadImage',
        'CLIPTextEncode',
        'KSampler',
        'ModelSamplingSD3',
      });
    });

    test('notes, reroutes, primitives and subgraph instances never count', () {
      final w = parseTemplateWorkflow(
        jsonEncode({
          'nodes': [
            {'id': 1, 'type': 'Note'},
            {'id': 2, 'type': 'MarkdownNote'},
            {'id': 3, 'type': 'Reroute'},
            {'id': 4, 'type': 'PrimitiveNode'},
            {'id': 5, 'type': _outer},
            // A node of ComfyUI's own, not of the interface.
            {'id': 6, 'type': 'PrimitiveInt'},
            {'id': 7, 'type': 'KSampler'},
          ],
        }),
      )!;
      expect(w.nodeTypes, {'PrimitiveInt', 'KSampler'});
    });

    test('a subgraph nested in a subgraph is read', () {
      // ComfyUI keeps every definition at the top (the fixture); the
      // schema also lets a subgraph carry its own.
      expect(_z.nodeTypes, contains('ImageScaleBy'));
      final w = parseTemplateWorkflow(
        jsonEncode({
          'nodes': [
            {'id': 1, 'type': _outer},
          ],
          'definitions': {
            'subgraphs': [
              {
                'id': _outer,
                'nodes': [
                  {'id': 1, 'type': _inner},
                ],
                'definitions': {
                  'subgraphs': [
                    {
                      'id': _inner,
                      'nodes': [
                        {
                          'id': 1,
                          'type': 'LoraLoaderModelOnly',
                          'properties': {
                            'models': [_model('deep.safetensors', 'loras')],
                          },
                        },
                      ],
                    },
                  ],
                },
              },
            ],
          },
        }),
      )!;
      expect(w.nodeTypes, {'LoraLoaderModelOnly'});
      expect([for (final f in w.files) f.name], ['deep.safetensors']);
    });

    test('a file declared twice is one file: the first declaration', () {
      final w = parseTemplateWorkflow(
        jsonEncode({
          'nodes': [
            {
              'id': 1,
              'type': 'CLIPLoader',
              'properties': {
                'models': [_model('t5.safetensors', 'text_encoders')],
              },
            },
            {
              'id': 2,
              'type': 'DualCLIPLoader',
              'properties': {
                'models': [
                  _model('t5.safetensors', 'clip'),
                  _model('clip_l.safetensors', 'clip'),
                ],
              },
            },
            {
              'id': 3,
              'type': 'UNETLoader',
              'properties': {
                'models': [_model('m.safetensors', 'diffusion_models')],
              },
            },
            {
              'id': 4,
              'type': 'UNETLoader',
              'properties': {
                'models': [_model('m.safetensors', 'unet')],
              },
            },
          ],
        }),
      )!;
      expect(
        [for (final f in w.files) '${f.directory}/${f.name}'],
        [
          'text_encoders/t5.safetensors',
          'clip/clip_l.safetensors',
          'diffusion_models/m.safetensors',
        ],
      );
    });

    test('without url, off Hugging Face or not weights: not downloadable', () {
      final w = parseTemplateWorkflow(
        jsonEncode({
          'nodes': [
            {
              'id': 1,
              'type': 'UpscaleModelLoader',
              'properties': {
                'models': [
                  {'name': 'no_url.safetensors', 'directory': 'checkpoints'},
                  {
                    'name': 'gh.safetensors',
                    'directory': 'checkpoints',
                    'url':
                        'https://github.com/o/r/releases/download/v1/'
                        'gh.safetensors',
                  },
                  {
                    'name': 'RealESRGAN_x4plus.pth',
                    'directory': 'upscale_models',
                    'url':
                        'https://huggingface.co/o/r/resolve/main/'
                        'RealESRGAN_x4plus.pth',
                  },
                ],
              },
            },
          ],
        }),
      )!;
      final byName = {for (final f in w.files) f.name: f};
      final noUrl = byName['no_url.safetensors']!;
      expect(noUrl.url, isNull);
      expect(noUrl.repo, isNull);
      expect(noUrl.downloadable, isFalse);
      final gitHub = byName['gh.safetensors']!;
      expect(gitHub.repo, isNull);
      expect(gitHub.downloadable, isFalse);
      // On Hugging Face, but not weights the app downloads.
      final pth = byName['RealESRGAN_x4plus.pth']!;
      expect(pth.repo, 'o/r');
      expect(pth.downloadable, isFalse);
    });

    test(
      'downloadable: a resolve on huggingface.co, weights, a plain name',
      () {
        const base = 'https://huggingface.co/o/r/resolve/main';
        bool ok(String url, {String name = 'x.safetensors'}) =>
            TemplateFile(name: name, directory: 'vae', url: url).downloadable;
        expect(ok('$base/x.safetensors'), isTrue);
        expect(ok('$base/sub/x.gguf', name: 'x.gguf'), isTrue);
        expect(ok('$base/x.safetensors?download=true'), isTrue);
        expect(
          ok('http://huggingface.co/o/r/resolve/main/x.safetensors'),
          isFalse,
        );
        expect(
          ok('https://huggingface.co.evil.com/o/r/resolve/main/x.safetensors'),
          isFalse,
        );
        expect(
          ok('https://cdn-lfs.huggingface.co/o/r/resolve/main/x.safetensors'),
          isFalse,
        );
        expect(
          ok('https://huggingface.co:8443/o/r/resolve/main/x.safetensors'),
          isFalse,
        );
        expect(
          ok('https://user@huggingface.co/o/r/resolve/main/x.safetensors'),
          isFalse,
        );
        expect(
          ok('https://huggingface.co/o/r/blob/main/x.safetensors'),
          isFalse,
        );
        expect(ok('https://huggingface.co/o/r/resolve/main'), isFalse);
        expect(ok('$base/sub%2Fx.safetensors'), isFalse);
        expect(ok('not a url'), isFalse);
        // An escape that is no UTF-8 makes Uri throw: here it is only false.
        expect(ok('$base/%ff.safetensors'), isFalse);
        expect(ok('$base/a%00b.safetensors'), isFalse);
        // What is fetched, and what is written, must both be weights.
        expect(ok('$base/x.bin'), isFalse);
        expect(ok('$base/x.safetensors', name: 'x.ckpt'), isFalse);
        // A plain name: never a path.
        for (final name in [
          'sub/x.safetensors',
          '../x.safetensors',
          'x..safetensors',
          r'sub\x.safetensors',
          '.safetensors',
        ]) {
          expect(ok('$base/x.safetensors', name: name), isFalse, reason: name);
        }
        // Review files-nul-name: dart:io cuts a path at a NUL, so
        // «sd15_fast.ckpt\u0000.safetensors» would land as sd15_fast.ckpt.
        // No control character, so the extension checked is the one
        // written.
        for (final name in [
          'sd15_fast.ckpt\u0000.safetensors',
          'line\nbreak.safetensors',
          'tab\t.safetensors',
          'bell\u0007.safetensors',
          'del\u007f.safetensors',
        ]) {
          expect(
            ok('$base/x.safetensors', name: name),
            isFalse,
            reason: name.codeUnits.toString(),
          );
        }

        final f = TemplateFile(
          name: 'x.safetensors',
          directory: 'vae',
          url: '$base/split_files/vae/x.safetensors?download=true',
        );
        expect(
          (f.repo, f.revision, f.repoPath),
          ('o/r', 'main', 'split_files/vae/x.safetensors'),
        );
      },
    );

    test('nodes without properties and odd entries never throw', () {
      final w = parseTemplateWorkflow(
        jsonEncode({
          'futureField': true,
          'nodes': [
            {'id': 1, 'type': 'KSampler'},
            {'id': 2, 'type': 'VAELoader', 'properties': 'odd'},
            {
              'id': 3,
              'type': 'CLIPLoader',
              'properties': {'models': 'odd'},
            },
            {
              'id': 4,
              'type': 'UNETLoader',
              'properties': {
                'models': [
                  'odd',
                  {'name': 'no_directory.safetensors'},
                  {'directory': 'vae'},
                  {
                    'name': 'ok.safetensors',
                    'directory': 'diffusion_models',
                    'url': 42,
                  },
                ],
              },
            },
            {'id': 5},
            {'id': 6, 'type': 7},
            'not a node',
          ],
          'definitions': {'subgraphs': 'odd'},
        }),
      )!;
      expect(w.nodeTypes, {
        'KSampler',
        'VAELoader',
        'CLIPLoader',
        'UNETLoader',
      });
      final ok = w.files.single;
      expect(ok.name, 'ok.safetensors');
      expect(ok.url, isNull);
      expect(ok.downloadable, isFalse);
    });

    test('a reply that is not a workflow is null', () {
      for (final body in ['', 'not json', '[]', 'null', '{"nodes": "odd"}']) {
        expect(parseTemplateWorkflow(body), isNull, reason: body);
      }
    });
  });

  group('parseObjectInfo', () {
    test('the nodes, the API nodes and the custom packs', () {
      expect(
        _facts.nodes,
        containsAll([
          'KSampler',
          'UNETLoader',
          'CLIPLoader',
          'VAELoader',
          'IdeogramTextToImageApi',
          'SaveImageWebsocket',
        ]),
      );
      // ComfyUI-GGUF does not load on this machine.
      expect(_facts.nodes, isNot(contains('UnetLoaderGGUF')));
      expect(_facts.apiNodes, {'IdeogramTextToImageApi'});
      expect(_facts.customPacks, {'websocket_image_save'});
    });

    test('a pack is the folder after custom_nodes.', () {
      final f = parseObjectInfo(
        jsonEncode({
          'UnetLoaderGGUF': {'python_module': 'custom_nodes.ComfyUI-GGUF'},
          'Dotted': {'python_module': 'custom_nodes.comfyui-foo.v2'},
          'Empty': {'python_module': 'custom_nodes.'},
          'Extra': {'python_module': 'comfy_extras.nodes_custom_sampler'},
          'Odd': 'not a map',
          'Text': {'api_node': 'true'},
        }),
      )!;
      expect(f.customPacks, {'ComfyUI-GGUF', 'comfyui-foo.v2'});
      expect(f.nodes, {
        'UnetLoaderGGUF',
        'Dotted',
        'Empty',
        'Extra',
        'Odd',
        'Text',
      });
      expect(f.apiNodes, isEmpty);
    });

    test('a reply that is not object_info is null', () {
      for (final body in ['', 'not json', '[]', 'null']) {
        expect(parseObjectInfo(body), isNull, reason: body);
      }
    });
  });

  group('isLocalTemplate', () {
    test('a partner template is never local', () {
      final partner = _template('api_ideogram_v4_6_t2i');
      expect(isLocalTemplate(partner, _facts), isFalse);
      expect(isLocalTemplate(partner, null), isFalse);
    });

    test('an API node makes a workflow not local', () {
      final z = _read('image_z_image_turbo', _z);
      final paid = z.copyWithWorkflow(
        files: z.files,
        nodeTypes: {...z.nodeTypes, 'IdeogramTextToImageApi'},
      );
      expect(isLocalTemplate(paid, _facts), isFalse);
    });

    test('otherwise local, without openSource or object_info too', () {
      expect(isLocalTemplate(_read('image_z_image_turbo', _z), _facts), isTrue);
      expect(
        isLocalTemplate(_read('video_wan2_2_5B_ti2v', _wan), _facts),
        isTrue,
      );
      expect(isLocalTemplate(_read('image_z_image_turbo', _z), null), isTrue);
    });

    test('read from the index alone, only openSource decides', () {
      final partner = _template('api_ideogram_v4_6_t2i');
      expect(partner.workflowRead, isFalse);
      expect(isLocalTemplate(partner, _facts), isFalse);
      final wan = _template('video_wan2_2_5B_ti2v');
      expect(wan.openSource, isNull);
      expect(isLocalTemplate(wan, _facts), isTrue);
      expect(isLocalTemplate(wan, null), isTrue);
      // Node types no read workflow vouches for are not looked at.
      const unread = ComfyTemplate(
        name: 'image_unread',
        title: 'Unread',
        category: 'Image',
        nodeTypes: {'IdeogramTextToImageApi'},
      );
      expect(isLocalTemplate(unread, _facts), isTrue);
    });
  });

  group('templateStateOf', () {
    final zImage = _read('image_z_image_turbo', _z);
    final wan = _read('video_wan2_2_5B_ti2v', _wan);

    TemplateState at(
      ComfyTemplate t,
      ModelFolderIndex index, {
      String? version = '0.46.0',
    }) => templateStateOf(t, index, facts: _facts, comfyVersion: version);

    test('Wan 2.2 5B here: its model sits in a subfolder, where ComfyUI '
        'does not find the name the workflow asks for (ruling R58)', () {
      final s = at(wan, thisMachineIndex);
      expect(s.template, same(wan));
      expect(s.readiness, TemplateReadiness.inSubfolder);
      expect(s.missing, isEmpty);
      // diffusion_models/wan22/wan2.2_ti2v_5B_fp16.safetensors: on the
      // disk, picked in ComfyUI's loader; no conflict, no download.
      expect(s.conflicts, isEmpty);
      expect(
        [for (final c in s.inSubfolder) (c.file.name, c.folder)],
        [('wan2.2_ti2v_5B_fp16.safetensors', 'diffusion_models/wan22/')],
      );
      expect(s.missingNode, isNull);
      expect(s.int8, isFalse);
    });

    test('Z-Image Turbo misses exactly its model and its encoder here', () {
      final s = at(zImage, thisMachineIndex);
      expect(s.readiness, TemplateReadiness.missingFiles);
      expect(
        [for (final f in s.missing) f.name],
        ['qwen_3_4b.safetensors', 'z_image_turbo_bf16.safetensors'],
      );
      expect(s.conflicts, isEmpty);
      expect(s.missingNode, isNull);
    });

    test('ready across the pairs: unet is diffusion_models, clip is '
        'text_encoders', () {
      final index = ModelFolderIndex(
        rootExists: true,
        files: [
          _f('unet/z_image_turbo_bf16.safetensors', 12309866400),
          _f('clip/qwen_3_4b.safetensors', 8044982048),
          _f('vae/ae.safetensors', 335304388),
        ],
      );
      final s = at(zImage, index);
      expect(s.readiness, TemplateReadiness.ready);
      expect(s.missing, isEmpty);
      expect(s.inSubfolder, isEmpty);
    });

    test('a missing node: the first one, before the missing files', () {
      final gguf = zImage.copyWithWorkflow(
        files: zImage.files,
        nodeTypes: {'KSampler', 'UnetLoaderGGUF', 'CLIPLoaderGGUF'},
      );
      final s = at(gguf, thisMachineIndex);
      expect(s.readiness, TemplateReadiness.missingNode);
      expect(s.missingNode, 'UnetLoaderGGUF');
      expect(s.missing, hasLength(2));

      // Without object_info nobody says a node is missing.
      final blind = templateStateOf(
        gguf,
        thisMachineIndex,
        facts: null,
        comfyVersion: '0.46.0',
      );
      expect(blind.missingNode, isNull);
      expect(blind.readiness, TemplateReadiness.missingFiles);
    });

    test('too old: a template for ComfyUI 0.99.0 on 0.46.0', () {
      final future = _read('video_hand_made_needs_comfy_0_99', _wan);
      expect(at(future, thisMachineIndex).readiness, TemplateReadiness.tooOld);
      // New enough, the disk decides: here Wan 2.2 5B's model sits in a
      // subfolder (ruling R58).
      expect(
        at(future, thisMachineIndex, version: '0.99.0').readiness,
        TemplateReadiness.inSubfolder,
      );
      expect(
        at(future, thisMachineIndex, version: '1.0.0').readiness,
        TemplateReadiness.inSubfolder,
      );
      // A ComfyUI never seen says nothing about its version.
      expect(
        at(future, thisMachineIndex, version: null).readiness,
        TemplateReadiness.inSubfolder,
      );

      // Too old comes first: the files and the node are still named.
      final worst = _template('video_hand_made_needs_comfy_0_99')
          .copyWithWorkflow(
            files: _z.files,
            nodeTypes: {..._z.nodeTypes, 'UnetLoaderGGUF'},
          );
      final s = at(worst, thisMachineIndex);
      expect(s.readiness, TemplateReadiness.tooOld);
      expect(s.missingNode, 'UnetLoaderGGUF');
      expect(s.missing, hasLength(2));
    });

    test('read from the index alone: unread, never ready', () {
      const empty = ModelFolderIndex(rootExists: true);
      final indexOnly = _template('image_z_image_turbo');
      for (final index in [empty, thisMachineIndex]) {
        final s = at(indexOnly, index);
        expect(s.readiness, TemplateReadiness.unread);
        expect(s.missing, isEmpty);
        expect(s.conflicts, isEmpty);
        expect(s.missingNode, isNull);
      }
      // Nor without object_info or a version.
      expect(
        templateStateOf(
          indexOnly,
          empty,
          facts: null,
          comfyVersion: null,
        ).readiness,
        TemplateReadiness.unread,
      );
      // Files nobody read from a workflow are not judged either.
      final unread = ComfyTemplate(
        name: 'image_unread',
        title: 'Unread',
        category: 'Image',
        files: [_z.files.first],
        nodeTypes: const {'UnetLoaderGGUF'},
      );
      final s = at(unread, empty);
      expect(s.readiness, TemplateReadiness.unread);
      expect(s.missing, isEmpty);
      expect(s.conflicts, isEmpty);
      expect(s.missingNode, isNull);
    });

    test('a read workflow that declares nothing is ready: the reading '
        'decides, not the emptiness', () {
      final basics = _template(
        'basic_mask_operations_and_compositing',
      ).copyWithWorkflow(files: const [], nodeTypes: const {});
      expect(basics.workflowRead, isTrue);
      expect(
        at(basics, const ModelFolderIndex(rootExists: true)).readiness,
        TemplateReadiness.ready,
      );
    });

    test('too old still wins over unread', () {
      final future = _template('video_hand_made_needs_comfy_0_99');
      expect(future.workflowRead, isFalse);
      expect(at(future, thisMachineIndex).readiness, TemplateReadiness.tooOld);
      expect(
        at(future, thisMachineIndex, version: '0.99.0').readiness,
        TemplateReadiness.unread,
      );
      expect(
        at(future, thisMachineIndex, version: null).readiness,
        TemplateReadiness.unread,
      );
    });

    test('Int8 is said by its tag', () {
      expect(
        at(_template('image_z_image_turbo_int8'), thisMachineIndex).int8,
        isTrue,
      );
      expect(at(zImage, thisMachineIndex).int8, isFalse);
    });

    group('conflicts', () {
      const url =
          'https://huggingface.co/Comfy-Org/flux2-dev/resolve/main/'
          'split_files/vae/flux2-vae.safetensors';
      // The size Hugging Face says (paths-info).
      final vae = TemplateFile(
        name: 'flux2-vae.safetensors',
        directory: 'vae',
        url: url,
        bytes: 336213556,
      );
      ComfyTemplate needing(TemplateFile f) =>
          zImage.copyWithWorkflow(files: [f], nodeTypes: const {'VAELoader'});
      ModelFolderIndex disk(List<IndexedFile> files) =>
          ModelFolderIndex(rootExists: true, files: files);

      test('another size where the download would go is a conflict', () {
        final s = at(
          needing(vae),
          disk([_f('vae/flux2-vae.safetensors', 168000000)]),
        );
        expect(s.readiness, TemplateReadiness.missingFiles);
        expect(s.missing, [vae]);
        expect(s.conflicts, [vae]);
      });

      test('the name at another path is never a conflict, nor ready', () {
        final other = at(
          needing(vae),
          disk([_f('vae/flux2/flux2-vae.safetensors', 168000000)]),
        );
        expect(other.missing, [vae]);
        expect(other.conflicts, isEmpty);
        expect(other.inSubfolder, isEmpty);

        // The same file in a subfolder: ComfyUI lists it as
        // flux2/flux2-vae.safetensors, never as the name the workflow asks
        // for (ruling R58).
        final same = at(
          needing(vae),
          disk([_f('vae/flux2/flux2-vae.safetensors', 336213556)]),
        );
        expect(same.readiness, TemplateReadiness.inSubfolder);
        expect(same.missing, isEmpty);
        expect(same.conflicts, isEmpty);
        expect(
          [for (final c in same.inSubfolder) (c.file, c.folder)],
          [(vae, 'vae/flux2/')],
        );
      });

      test('a size nobody said yet: the name is enough', () {
        final unsized = TemplateFile(
          name: 'flux2-vae.safetensors',
          directory: 'vae',
          url: url,
        );
        final s = at(
          needing(unsized),
          disk([_f('vae/flux2-vae.safetensors', 168000000)]),
        );
        expect(s.readiness, TemplateReadiness.ready);
        expect(s.conflicts, isEmpty);
      });

      // Ruling R58: ComfyUI's own lookup (folder_paths.get_full_path) finds
      // a bare name only at <folder>/<name>, for the folders of its pair in
      // ComfyUI's order (unet before diffusion_models, text_encoders before
      // clip); the first that holds it wins, and never a subfolder.
      group('as ComfyUI finds a name', () {
        const zUrl =
            'https://huggingface.co/Comfy-Org/z_image_turbo/resolve/main/'
            'split_files/diffusion_models/z_image_turbo_bf16.safetensors';
        final model = TemplateFile(
          name: 'z_image_turbo_bf16.safetensors',
          directory: 'diffusion_models',
          url: zUrl,
          bytes: 12309866400,
        );

        test('another file in unet, which ComfyUI reads before '
            'diffusion_models, is in the way: no download, before and after '
            'the right file lands', () {
          final before = at(
            needing(model),
            disk([_f('unet/z_image_turbo_bf16.safetensors', 11000000000)]),
          );
          expect(before.missing, [model]);
          expect(before.conflicts, [model]);

          // The right file in diffusion_models: ComfyUI still loads unet's.
          final after = at(
            needing(model),
            disk([
              _f('unet/z_image_turbo_bf16.safetensors', 11000000000),
              _f(
                'diffusion_models/z_image_turbo_bf16.safetensors',
                12309866400,
              ),
            ]),
          );
          expect(after.readiness, isNot(TemplateReadiness.ready));
          expect(after.conflicts, [model]);
        });

        test('another file in text_encoders, which ComfyUI reads before '
            'clip, is in the way of a clip file', () {
          final enc = TemplateFile(
            name: 'enc.safetensors',
            directory: 'clip',
            url: 'https://huggingface.co/o/r/resolve/main/enc.safetensors',
            bytes: 1000,
          );
          final s = at(
            needing(enc),
            disk([_f('text_encoders/enc.safetensors', 999)]),
          );
          expect(s.missing, [enc]);
          expect(s.conflicts, [enc]);
        });

        test('the app\'s own Wan recipe on the disk: Wan 2.2 5B\'s model '
            'sits in diffusion_models/wan22/, where ComfyUI never finds the '
            'bare name the workflow asks for: not ready', () {
          final recipe = recipeEntries.singleWhere(
            (r) => r.id == 'wan22-ti2v-5b',
          );
          final index = ModelFolderIndex(
            rootExists: true,
            files: [
              for (final f in recipe.files)
                IndexedFile(folder: f.folder, relPath: f.path, bytes: f.bytes),
            ],
          );
          final s = at(wan, index);
          expect(s.readiness, isNot(TemplateReadiness.ready));
          // Nothing to download: the file is on the disk.
          expect(s.missing, isEmpty);
          expect(s.conflicts, isEmpty);
          expect(s.readiness, TemplateReadiness.inSubfolder);
          expect(
            [for (final c in s.inSubfolder) (c.file.name, c.folder)],
            [('wan2.2_ti2v_5B_fp16.safetensors', 'diffusion_models/wan22/')],
          );
        });

        test('the right file where ComfyUI reads first wins over another '
            'one read after it', () {
          final s = at(
            needing(model),
            disk([
              _f('unet/z_image_turbo_bf16.safetensors', 12309866400),
              _f('diffusion_models/z_image_turbo_bf16.safetensors', 5),
            ]),
          );
          expect(s.readiness, TemplateReadiness.ready);
          expect(s.conflicts, isEmpty);
        });

        test('another file read after the place the download writes is no '
            'conflict: the download comes first', () {
          final unet = TemplateFile(
            name: 'z_image_turbo_bf16.safetensors',
            directory: 'unet',
            url: zUrl,
            bytes: 12309866400,
          );
          final s = at(
            needing(unet),
            disk([_f('diffusion_models/z_image_turbo_bf16.safetensors', 5)]),
          );
          expect(s.missing, [unet]);
          expect(s.conflicts, isEmpty);
          expect(s.readiness, TemplateReadiness.missingFiles);
        });

        test('a copy in a subfolder at another size is another file: the '
            'download is offered', () {
          final s = at(
            needing(model),
            disk([_f('unet/old/z_image_turbo_bf16.safetensors', 5)]),
          );
          expect(s.missing, [model]);
          expect(s.conflicts, isEmpty);
          expect(s.inSubfolder, isEmpty);
        });

        test('a copy in a subfolder beside a missing file: the missing one '
            'decides the readiness, the copy is still said', () {
          final vaeFile = TemplateFile(
            name: 'ae.safetensors',
            directory: 'vae',
            url: 'https://huggingface.co/o/r/resolve/main/ae.safetensors',
            bytes: 335304388,
          );
          final s = at(
            zImage.copyWithWorkflow(
              files: [model, vaeFile],
              nodeTypes: const {'VAELoader'},
            ),
            disk([
              _f(
                'diffusion_models/z/z_image_turbo_bf16.safetensors',
                12309866400,
              ),
            ]),
          );
          expect(s.readiness, TemplateReadiness.missingFiles);
          expect(s.missing, [vaeFile]);
          expect(
            [for (final c in s.inSubfolder) c.folder],
            ['diffusion_models/z/'],
          );
        });
      });

      // Ruling R61 (review ORD-1): a folder read only in part may hold the
      // file beyond what was read.
      group('a folder read in part', () {
        final model = TemplateFile(
          name: 'z_image_turbo_bf16.safetensors',
          directory: 'diffusion_models',
          url:
              'https://huggingface.co/Comfy-Org/z_image_turbo/resolve/main/'
              'split_files/diffusion_models/z_image_turbo_bf16.safetensors',
          bytes: 12309866400,
        );
        final lora = TemplateFile(
          name: 'lightning.safetensors',
          directory: 'loras',
          url: 'https://huggingface.co/o/r/resolve/main/lightning.safetensors',
          bytes: 1000,
        );
        ModelFolderIndex cut(Set<String> folders, List<IndexedFile> files) =>
            ModelFolderIndex(
              rootExists: true,
              files: files,
              cutFolders: folders,
            );

        test('a file it does not hold is not read: never missing, never '
            'downloaded', () {
          final s = at(
            needing(lora),
            cut({'loras'}, [_f('loras/a.safetensors', 1)]),
          );
          expect(s.missing, isEmpty);
          expect(s.conflicts, isEmpty);
          expect(s.readiness, isNot(TemplateReadiness.missingFiles));
          expect(s.readiness, isNot(TemplateReadiness.ready));
          expect(s.readiness, TemplateReadiness.filesNotRead);
          expect(s.notRead, [lora]);
          expect(s.notReadIn, {'loras'});
        });

        test('the pair counts: unet read in part, a diffusion_models file '
            'is not read', () {
          final s = at(needing(model), cut({'unet'}, const []));
          expect(s.missing, isEmpty);
          expect(s.readiness, isNot(TemplateReadiness.ready));
          expect(s.notReadIn, {'unet'});
        });

        test('what it holds is still judged: there, or in the way', () {
          final there = at(
            needing(lora),
            cut({'loras'}, [_f('loras/lightning.safetensors', 1000)]),
          );
          expect(there.readiness, TemplateReadiness.ready);
          final other = at(
            needing(lora),
            cut({'loras'}, [_f('loras/lightning.safetensors', 5)]),
          );
          expect(other.conflicts, [lora]);
          expect(other.missing, [lora]);
        });

        test('another folder read in part changes nothing here', () {
          final s = at(needing(model), cut({'loras'}, const []));
          expect(s.missing, [model]);
          expect(s.readiness, TemplateReadiness.missingFiles);
        });
      });

      group('fileSpotOf', () {
        test('there, in the way, in a subfolder, missing; the file found', () {
          ModelFolderIndex d(List<IndexedFile> files) => disk(files);
          final bare = _f('unet/a.safetensors', 10);
          expect(
            fileSpotOf(
              d([bare]),
              folder: 'diffusion_models',
              name: 'a.safetensors',
              bytes: 10,
            ),
            (spot: FileSpot.there, copy: bare),
          );
          expect(
            fileSpotOf(
              d([bare]),
              folder: 'diffusion_models',
              name: 'a.safetensors',
              bytes: 11,
            ),
            (spot: FileSpot.inTheWay, copy: bare),
          );
          final sub = _f('diffusion_models/s/a.safetensors', 10);
          expect(
            fileSpotOf(
              d([sub]),
              folder: 'unet',
              name: 'a.safetensors',
              bytes: 10,
            ),
            (spot: FileSpot.inSubfolder, copy: sub),
          );
          expect(
            fileSpotOf(
              d(const []),
              folder: 'vae',
              name: 'a.safetensors',
              bytes: 10,
            ),
            (spot: FileSpot.missing, copy: null),
          );
          expect(subfolderOf(sub), 'diffusion_models/s/');
          expect(subfolderOf(bare), 'unet/');
        });
      });

      test('only a file the app would download can be in the way', () {
        final elsewhere = TemplateFile(
          name: 'flux2-vae.safetensors',
          directory: 'vae',
          url:
              'https://github.com/o/r/releases/download/v1/flux2-vae.safetensors',
          bytes: 336213556,
        );
        final s = at(
          needing(elsewhere),
          disk([_f('vae/flux2-vae.safetensors', 168000000)]),
        );
        expect(s.missing, [elsewhere]);
        expect(s.conflicts, isEmpty);
      });
    });
  });
}
