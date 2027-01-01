/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:common/data/enums/sort_kind_enum.dart';
import 'package:common/data/enums/sort_mode_enum.dart';
import 'package:common/data/model/sort_configuration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobileraker_pro/spoolman/dto/get_spool.dart';
import 'package:mobileraker_pro/spoolman/dto/spool_group.dart';
import 'package:mobileraker_pro/spoolman/dto/spoolman_entity_type_enum.dart';
import 'package:mobileraker_pro/spoolman/dto/update_spool.dart';
import 'package:mobileraker_pro/spoolman/service/spoolman_service.dart';
import 'package:mobileraker_pro/spoolman/spoolman_sort.dart';
import 'package:test_support/test_support.dart';

// Covers the Spoolman service of the mobileraker_pro package this app is built with.
// The JSON is what Spoolman 0.27.1 answers through the proxy of Moonraker, reduced to the interesting part.
void main() {
  Map<String, dynamic> vendorJson(int id, String name) => {
    'id': id,
    'registered': '2026-01-01T12:00:00Z',
    'name': name,
    'empty_spool_weight': 170.0,
    'extra': <String, dynamic>{},
  };

  Map<String, dynamic> filamentJson(int id, String name) => {
    'id': id,
    'registered': '2026-01-02T12:00:00Z',
    'name': name,
    'vendor': vendorJson(2, 'Eryone'),
    'material': 'TPU',
    'density': 1.24,
    'diameter': 1.75,
    'weight': 1000.0,
    'spool_weight': 170.0,
    'color_hex': '006AFF',
    'extra': <String, dynamic>{},
    'tags': <dynamic>[],
  };

  Map<String, dynamic> spoolJson(int id) => {
    'id': id,
    'registered': '2026-06-01T12:00:00Z',
    'filament': filamentJson(8, 'Transparent Blue'),
    'price': 0.0,
    'remaining_weight': 750.0,
    'initial_weight': 1000.0,
    'spool_weight': 170.0,
    'used_weight': 250.0,
    'remaining_length': 250000.0,
    'used_length': 82500.0,
    'archived': false,
    'extra': {'batch_code': '"B7-2291"'},
    'tags': <dynamic>[],
  };

  /// What the proxy of Moonraker answers with `use_v2_response`.
  Map<String, dynamic> ok(Object? response, [Map<String, dynamic> headers = const {}]) => {
    'response': response,
    'response_headers': {'Content-Type': 'application/json', ...headers},
    'error': null,
  };

  Map<String, dynamic> failed(int statusCode, String message) => {
    'response': null,
    'response_headers': <String, dynamic>{},
    'error': {'status_code': statusCode, 'message': message},
  };

  setUpAll(setUpTestLogger);

  late FakeJsonRpcClient rpc;
  late SpoolmanService service;

  /// A service whose Spoolman answers the requests to a path with [answers] (`METHOD /path`).
  void spoolman(Map<String, Map<String, dynamic> Function(Map params)> answers, {int? activeSpool}) {
    rpc = FakeJsonRpcClient(
      responses: {
        'server.spoolman.proxy': (params) {
          final request = '${params['request_method']} ${params['path']}';
          return answers[request]?.call(params as Map) ?? failed(404, 'Nothing at $request');
        },
        'server.spoolman.get_spool_id': (_) => {'spool_id': activeSpool},
        'server.spoolman.post_spool_id': (params) => {'spool_id': (params as Map)['spool_id']},
      },
    );
    service = SpoolmanService(rpc);
  }

  /// The parameters of the requests sent to the proxy.
  List<Map> proxied() => [
    for (final call in rpc.calls)
      if (call.method == 'server.spoolman.proxy') call.params as Map,
  ];

  tearDown(() => service.dispose());

  group('lists', () {
    test('reads a page of spools with the number of all matches', () async {
      spoolman({
        'GET /v1/spool': (_) => ok([spoolJson(1), spoolJson(2)], {'X-Total-Count': '7'}),
      });

      final result = await service.spoolList(page: 1, pageSize: 2, filter: {'allow_archived': true, 'sort': 'id:asc'});

      expect(proxied().single, {
        'request_method': 'GET',
        'path': '/v1/spool',
        'query': 'allow_archived=true&sort=id%3Aasc&limit=2&offset=2',
        'use_v2_response': true,
      });
      expect(result.items.map((s) => s.id), [1, 2]);
      expect(result.totalItems, 7);
      expect(result.page, 1);
      expect(result.hasNextPage, isTrue);

      final spool = result.items.first;
      expect(spool.filament.name, 'Transparent Blue');
      expect(spool.filament.vendor?.name, 'Eryone');
      expect(spool.remainingWeight, 750);
      expect(spool.progress, 0.75);
      expect(spool.extra, {'batch_code': '"B7-2291"'});
    });

    test('without a page size all spools are one page', () async {
      spoolman({
        'GET /v1/spool': (_) => ok([spoolJson(1), spoolJson(2), spoolJson(3)], {'x-total-count': '3'}),
      });

      final result = await service.spoolList();

      expect(proxied().single.containsKey('query'), isFalse);
      expect(result.items, hasLength(3));
      expect(result.hasNextPage, isFalse);
    });

    test('filter values without a value are not sent, lists are comma separated', () async {
      spoolman({'GET /v1/filament': (_) => ok([filamentJson(8, 'Blue')])});

      await service.filamentList(
        filter: {
          'material': null,
          'vendor.id': [1, 2],
          'name': '"Blue"',
        },
      );

      expect(Uri.splitQueryString(proxied().single['query'] as String), {'vendor.id': '1,2', 'name': '"Blue"'});
    });

    test('groups the spools on an axis', () async {
      spoolman({
        'GET /v1/spool/group': (_) => ok(
          [
            {
              'group_by': 'filament',
              'key': '8',
              'spool_count': 2,
              'in_use_count': 1,
              'total_remaining_weight': 1750.0,
              'last_used': '2026-12-01T08:00:00Z',
              'filament': filamentJson(8, 'Transparent Blue'),
            },
            {'group_by': 'filament', 'key': null, 'spool_count': 1, 'in_use_count': 0},
          ],
          {'X-Total-Count': '2'},
        ),
      });

      final result = await service.spoolGroups(SpoolGroupBy.filament, pageSize: 20, filter: {'sort': 'group.title:asc'});

      expect(Uri.splitQueryString(proxied().single['query'] as String), {
        'sort': 'group.title:asc',
        'group_by': 'filament',
        'limit': '20',
        'offset': '0',
      });
      expect(result.items.first.filament?.id, 8);
      expect(result.items.first.spoolCount, 2);
      expect(result.items.first.totalRemainingWeight, 1750);
      expect(result.items.last.key, isNull);
    });

    test('reads the materials and locations', () async {
      spoolman({
        'GET /v1/material': (_) => ok(['PLA', 'PETG']),
        'GET /v1/location': (_) => ok(['Dry box']),
      });

      expect(await service.allMaterials(), ['PLA', 'PETG']);
      expect(await service.allLocations(), ['Dry box']);
    });

    test('unwraps the hits of a search', () async {
      spoolman({
        'GET /v1/search': (_) => ok({
          'spools': [
            {'spool': spoolJson(1), 'match_field': 'comment'},
          ],
          'filaments': [
            {'filament': filamentJson(8, 'Transparent Blue'), 'match_field': 'name'},
          ],
          'vendors': [
            {'vendor': vendorJson(2, 'Eryone'), 'match_field': 'name'},
          ],
          'is_color_query': false,
        }),
      });

      final result = await service.search('blue tpu');

      expect(Uri.splitQueryString(proxied().single['query'] as String)['q'], 'blue tpu');
      expect(result.spools.single.id, 1);
      expect(result.filaments.single.id, 8);
      expect(result.vendors.single.name, 'Eryone');
    });

    test('finds spools and filaments by the UID of an NFC tag', () async {
      spoolman({
        'GET /v1/spool': (_) => ok([spoolJson(1)]),
        'GET /v1/filament': (_) => ok([filamentJson(8, 'Blue')]),
      });

      expect((await service.spoolsByTag('04A1B2')).single.id, 1);
      expect((await service.filamentsByTag('04A1B2')).single.id, 8);

      expect(Uri.splitQueryString(proxied().first['query'] as String), {'tag': '04A1B2', 'allow_archived': 'true'});
      expect(proxied().last['query'], 'tag=04A1B2');
    });
  });

  group('single entities', () {
    test('reads a spool, a filament and a manufacturer', () async {
      spoolman({
        'GET /v1/spool/1': (_) => ok(spoolJson(1)),
        'GET /v1/filament/8': (_) => ok(filamentJson(8, 'Blue')),
        'GET /v1/vendor/2': (_) => ok(vendorJson(2, 'Eryone')),
      });

      expect((await service.spool(1))?.id, 1);
      expect((await service.filament(8))?.name, 'Blue');
      expect((await service.vendor(2))?.spoolWeight, 170);
    });

    test('an unknown ID is no entity', () async {
      spoolman({});

      expect(await service.spool(999), isNull);
      expect(await service.filament(999), isNull);
      expect(await service.vendor(999), isNull);
    });

    test('other errors of Spoolman are thrown with their status', () async {
      spoolman({'GET /v1/spool/1': (_) => failed(500, 'Database is locked')});

      await expectLater(
        service.spool(1),
        throwsA(
          isA<SpoolmanException>()
              .having((e) => e.statusCode, 'statusCode', 500)
              .having((e) => e.message, 'message', contains('Database is locked')),
        ),
      );
    });
  });

  group('active spool', () {
    test('is the spool Moonraker tracks', () async {
      spoolman({'GET /v1/spool/3': (_) => ok(spoolJson(3))}, activeSpool: 3);

      expect((await service.getActiveSpool())?.id, 3);
    });

    test('is none without a tracked spool, Spoolman is not asked', () async {
      spoolman({});

      expect(await service.getActiveSpool(), isNull);
      expect(proxied(), isEmpty);
    });

    test('is set and cleared in Moonraker', () async {
      spoolman({});

      await service.setActiveSpool(GetSpool.fromJson(spoolJson(4)));
      await service.clearActiveSpool();

      expect(
        [
          for (final call in rpc.calls) [call.method, call.params],
        ],
        [
          [
            'server.spoolman.post_spool_id',
            {'spool_id': 4},
          ],
          [
            'server.spoolman.post_spool_id',
            {'spool_id': null},
          ],
        ],
      );
    });
  });

  group('changes', () {
    late GetSpool spool;

    setUp(() {
      spoolman({
        for (final request in ['PATCH /v1/spool/1', 'PUT /v1/spool/1/use', 'PUT /v1/spool/1/measure', 'POST /v1/spool'])
          request: (_) => ok(spoolJson(1)),
        'DELETE /v1/spool/1': (_) => ok(null),
      });
      spool = GetSpool.fromJson(spoolJson(1));
    });

    test('archives and unarchives a spool', () async {
      await service.archiveSpool(spool);
      await service.archiveSpool(spool, false);

      expect(proxied().map((p) => p['body']), [
        {'archived': true},
        {'archived': false},
      ]);
      expect(proxied().first['request_method'], 'PATCH');
    });

    test('books used filament by weight or by length', () async {
      await service.adjustFilamentOnSpool(spool: spool, weight: 12.5);
      await service.adjustFilamentOnSpool(spool: spool, length: -300);

      expect(proxied().map((p) => p['body']), [
        {'use_weight': 12.5},
        {'use_length': -300.0},
      ]);
      expect(proxied().first['path'], '/v1/spool/1/use');
    });

    test('measures a spool by its gross weight', () async {
      await service.measureSpool(spool: spool, grossWeight: 642);

      expect(proxied().single['path'], '/v1/spool/1/measure');
      expect(proxied().single['body'], {'weight': 642.0});
    });

    test('an update only sends the set fields, cleared ones as null', () async {
      await service.updateSpool(const UpdateSpool(id: 1, location: 'Dry box', cleared: {'comment'}));

      expect(proxied().single['request_method'], 'PATCH');
      expect(proxied().single['path'], '/v1/spool/1');
      expect(proxied().single['body'], {'location': 'Dry box', 'comment': null});
    });

    test('deleting answers with the deleted spool', () async {
      expect(await service.deleteSpool(spool), spool);

      expect(proxied().single['request_method'], 'DELETE');
      expect(proxied().single['path'], '/v1/spool/1');
    });
  });

  group('tags', () {
    late GetSpool spool;

    setUp(() => spool = GetSpool.fromJson(spoolJson(1)));

    test('links a tag to a spool or a filament', () async {
      Map<String, dynamic> linked(Map params) => ok({
        'uid': (params['body'] as Map)['uid'],
        'format': (params['body'] as Map)['format'],
        'added': '2027-01-01T12:00:00Z',
      });
      spoolman({'POST /v1/spool/1/tag': linked, 'POST /v1/filament/8/tag': linked});

      final tag = await service.linkTag(spool, '04A1B2C3', format: 'ntag');
      await service.linkTag(spool.filament, '04FFEE');

      expect(tag.uid, '04A1B2C3');
      expect(tag.format, 'ntag');
      expect(tag.displayUid, '04:A1:B2:C3');
      expect(proxied().map((p) => p['body']), [
        {'uid': '04A1B2C3', 'format': 'ntag'},
        {'uid': '04FFEE'},
      ]);
    });

    test('a tag that is linked to something else is a conflict', () async {
      spoolman({'POST /v1/spool/1/tag': (_) => failed(409, 'Tag 04A1B2C3 is already linked to spool 5.')});

      await expectLater(
        service.linkTag(spool, '04A1B2C3'),
        throwsA(isA<SpoolmanException>().having((e) => e.isConflict, 'isConflict', isTrue)),
      );
    });

    test('unlinks a tag', () async {
      spoolman({'DELETE /v1/spool/1/tag/04A1B2C3': (_) => ok(null)});

      await service.unlinkTag(spool, '04A1B2C3');

      expect(proxied().single['request_method'], 'DELETE');
      expect(proxied().single['path'], '/v1/spool/1/tag/04A1B2C3');
    });

    test('manufacturers have no tags', () async {
      spoolman({});

      expect(() => service.linkTag(spool.filament.vendor!, '04A1B2C3'), throwsArgumentError);
    });
  });

  group('server', () {
    test('reads the version', () async {
      spoolman({
        'GET /v1/info': (_) => ok({
          'version': '0.27.1',
          'debug_mode': false,
          'automatic_backups': true,
          'data_dir': '/data',
          'logs_dir': '/logs',
          'backups_dir': '/backups',
          'db_type': 'sqlite',
          'git_commit': 'ff8efd5',
          'build_date': '2026-10-31T12:00:00Z',
        }),
      });

      final info = await service.getServerInfo();

      expect(info.version, '0.27.1');
      expect(info.supportsSpoolGroups, isTrue);
      expect(info.supportsSearch, isTrue);
    });

    test('reads the currency, which Spoolman stores as JSON', () async {
      spoolman({
        'GET /v1/setting/currency': (_) => ok({'value': '"CHF"', 'is_set': true, 'type': 'string'}),
      });

      expect(await service.getSystemCurrency(), 'CHF');
    });

    test('reads the extra fields in their order', () async {
      Map<String, dynamic> field(String key, int order) => {
        'name': key,
        'order': order,
        'field_type': 'text',
        'default_value': '""',
        'key': key,
        'entity_type': 'spool',
      };
      spoolman({
        'GET /v1/field/spool': (_) => ok([field('second', 2), field('first', 1)]),
      });

      final fields = await service.getExtraFieldsFor(SpoolmanEntityType.spool);

      expect(fields.map((f) => f.key), ['first', 'second']);
    });
  });

  group('sort query', () {
    String? query(SpoolmanSortTarget target, SortMode mode, SortKind kind) =>
        target.query(SortConfiguration(mode, kind));

    test('spools', () {
      expect(query(SpoolmanSortTarget.spools, SortMode.spoolId, SortKind.descending), 'id:desc');
      expect(query(SpoolmanSortTarget.spools, SortMode.spoolLastUsed, SortKind.descending), 'last_used:desc,id:asc');
      expect(
        query(SpoolmanSortTarget.spools, SortMode.name, SortKind.ascending),
        'filament.vendor.name:asc,filament.name:asc,id:asc',
      );
    });

    test('groups have no ID to fall back to', () {
      expect(query(SpoolmanSortTarget.spoolGroups, SortMode.name, SortKind.ascending), 'group.title:asc');
      expect(query(SpoolmanSortTarget.spoolGroups, SortMode.spoolCount, SortKind.descending), 'group.spool_count:desc');
    });

    test('every offered mode of a list has a query', () {
      for (final target in SpoolmanSortTarget.values) {
        for (final mode in target.modes) {
          expect(query(target, mode, SortKind.ascending), isNotNull, reason: '$target $mode');
        }
      }
    });

    test('a mode the list does not offer has none', () {
      expect(query(SpoolmanSortTarget.vendors, SortMode.spoolmanPrice, SortKind.ascending), isNull);
      expect(query(SpoolmanSortTarget.spoolGroups, SortMode.spoolLocation, SortKind.ascending), isNull);
    });
  });
}
