/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'package:common/data/dto/machine/afc/afc.dart';
import 'package:common/data/dto/machine/afc/afc_lane.dart';
import 'package:flutter_test/flutter_test.dart';

// Taken from a printer running AFC 1.2.16, reduced to the interesting part
const Map<String, dynamic> _afcJson = {
  'bypass_state': false,
  'current_lane': null,
  'current_load': 'CANVAS_1',
  'current_state': 'Idle',
  'error_state': false,
  'extruders': ['extruder'],
  'lanes': ['CANVAS_1', 'CANVAS_2', 'CANVAS_3', 'CANVAS_4'],
  'message': {'message': '', 'type': ''},
  'units': ['canvas CANVAS_1'],
  'version': '1.2.16',
};

const Map<String, dynamic> _laneJson = {
  'color': '#FF8B00',
  'current_map': 'T3',
  'extruder': 'extruder',
  'filament_status': 'Ready',
  'hub': 'toolhead_4way_hub',
  'initial_weight': 1000,
  'lane': 3,
  'load': true,
  'loaded_to_hub': false,
  'map': ['T3'],
  'material': 'PLA',
  'name': 'CANVAS_3',
  'prep': true,
  'runout_lane': null,
  'spool_id': null,
  'status': 'None',
  'tool_loaded': false,
  'unit': 'CANVAS_1',
  'weight': 806.7224849206232,
};

void main() {
  group('Afc', () {
    test('fromJson', () {
      final afc = Afc.fromJson(_afcJson);

      expect(afc.currentLoad, 'CANVAS_1');
      expect(afc.currentState, 'Idle');
      expect(afc.errorState, isFalse);
      expect(afc.lanes, ['CANVAS_1', 'CANVAS_2', 'CANVAS_3', 'CANVAS_4']);
      expect(afc.message, '');
      expect(afc.hasMessage, isFalse);
    });

    for (final (raw, expected) in [
      ('http://spoolman.local:7912', true),
      (null, false),
      ('', false),
      // What toJson makes of it, for partial updates
      (true, true),
      (false, false),
    ]) {
      test('hasSpoolman of "$raw" is $expected', () {
        expect(Afc.fromJson({..._afcJson, 'spoolman': raw}).hasSpoolman, expected);
      });
    }

    test('partialUpdate - keeps that AFC knows Spoolman', () {
      final old = Afc.fromJson({..._afcJson, 'spoolman': 'http://spoolman.local:7912'});

      final updated = Afc.partialUpdate(old, {'current_state': 'Loading'});

      expect(updated.hasSpoolman, isTrue);
      expect(Afc.partialUpdate(updated, {'spoolman': null}).hasSpoolman, isFalse);
    });

    test('fromJson - nothing loaded', () {
      final afc = Afc.fromJson({..._afcJson, 'current_load': null});

      expect(afc.currentLoad, isNull);
    });

    test('partialUpdate - without a current object', () {
      final afc = Afc.partialUpdate(null, _afcJson);

      expect(afc.lanes, hasLength(4));
    });

    test('partialUpdate - state and message', () {
      final old = Afc.fromJson(_afcJson);

      final updated = Afc.partialUpdate(old, {
        'current_state': 'Error',
        'error_state': true,
        'message': {'message': 'CANVAS_2 failed to load', 'type': 'error'},
      });

      expect(updated.currentState, 'Error');
      expect(updated.errorState, isTrue);
      expect(updated.message, 'CANVAS_2 failed to load');
      expect(updated.hasMessage, isTrue);
      // Untouched
      expect(updated.currentLoad, 'CANVAS_1');
      expect(updated.lanes, hasLength(4));
    });

    test('partialUpdate - keeps the message of an update without one', () {
      final old = Afc.partialUpdate(Afc.fromJson(_afcJson), {
        'message': {'message': 'Some message', 'type': 'warning'},
      });

      final updated = Afc.partialUpdate(old, {'current_load': 'CANVAS_2'});

      expect(updated.message, 'Some message');
      expect(updated.currentLoad, 'CANVAS_2');
    });
  });

  group('AfcLane', () {
    test('fromJson', () {
      final lane = AfcLane.fromJson(_laneJson);

      expect(lane.name, 'CANVAS_3');
      expect(lane.unit, 'CANVAS_1');
      expect(lane.extruder, 'extruder');
      expect(lane.color, '#FF8B00');
      expect(lane.hexColor, 'FF8B00');
      expect(lane.material, 'PLA');
      expect(lane.weight, closeTo(806.72, 0.01));
      expect(lane.map, ['T3']);
      expect(lane.runoutLane, isNull);
      expect(lane.prep, isTrue);
      expect(lane.load, isTrue);
      expect(lane.toolLoaded, isFalse);
      expect(lane.isEmpty, isFalse);
    });

    test('fromJson - the passed name wins', () {
      final lane = AfcLane.fromJson({..._laneJson}..remove('name'), 'lane7');

      expect(lane.name, 'lane7');
    });

    test('fromJson - only the name', () {
      final lane = AfcLane.fromJson(const {}, 'lane1');

      expect(lane.name, 'lane1');
      expect(lane.hexColor, isNull);
      expect(lane.weight, isNull);
      expect(lane.map, isEmpty);
      expect(lane.isEmpty, isTrue);
    });

    test('fromJson - a single tool instead of a list', () {
      final lane = AfcLane.fromJson({..._laneJson, 'map': 'T1'});

      expect(lane.map, ['T1']);
    });

    test('fromJson - weight as string', () {
      final lane = AfcLane.fromJson({..._laneJson, 'weight': '850'});

      expect(lane.weight, 850);
    });

    for (final (raw, expected) in [
      ('#ff8b00', 'FF8B00'),
      ('FF8B00', 'FF8B00'),
      (' #000000 ', '000000'),
      ('', null),
      ('#FFF', null),
      ('not a color', null),
      (null, null),
    ]) {
      test('hexColor of "$raw" is $expected', () {
        expect(AfcLane(name: 'lane1', color: raw).hexColor, expected);
      });
    }

    test('partialUpdate - filament', () {
      final old = AfcLane.fromJson(_laneJson);

      final updated = AfcLane.partialUpdate(old, {'color': '#00FF00', 'material': 'ABS', 'weight': 500.0});

      expect(updated.hexColor, '00FF00');
      expect(updated.material, 'ABS');
      expect(updated.weight, 500);
      // Untouched
      expect(updated.name, 'CANVAS_3');
      expect(updated.map, ['T3']);
      expect(updated.prep, isTrue);
    });

    test('partialUpdate - loaded into the toolhead', () {
      final old = AfcLane.fromJson(_laneJson);

      final updated = AfcLane.partialUpdate(old, {'tool_loaded': true, 'runout_lane': 'CANVAS_2'});

      expect(updated.toolLoaded, isTrue);
      expect(updated.runoutLane, 'CANVAS_2');
    });

    for (final (raw, expected) in [
      (12, 12),
      ('12', 12),
      (null, null),
      ('', null),
    ]) {
      test('spoolId of "$raw" is $expected', () {
        expect(AfcLane.fromJson({..._laneJson, 'spool_id': raw}).spoolId, expected);
      });
    }

    test('partialUpdate - spool assigned and removed', () {
      final assigned = AfcLane.partialUpdate(AfcLane.fromJson(_laneJson), {'spool_id': 12});
      expect(assigned.spoolId, 12);
      expect(AfcLane.partialUpdate(assigned, {'weight': 500.0}).spoolId, 12);
      expect(AfcLane.partialUpdate(assigned, {'spool_id': null}).spoolId, isNull);
    });

    for (final (raw, expected) in [
      ('CANVAS_2', 'CANVAS_2'),
      (null, null),
      ('', null),
      ('NONE', null),
      ('none', null),
    ]) {
      test('runoutLane of "$raw" is $expected', () {
        expect(AfcLane.fromJson({..._laneJson, 'runout_lane': raw}).runoutLane, expected);
      });
    }

    test('partialUpdate - runout lane removed', () {
      final old = AfcLane.fromJson({..._laneJson, 'runout_lane': 'CANVAS_2'});
      expect(old.runoutLane, 'CANVAS_2');

      final updated = AfcLane.partialUpdate(old, {'runout_lane': null});

      expect(updated.runoutLane, isNull);
      expect(updated.material, 'PLA');
    });

    test('partialUpdate - filament removed', () {
      final old = AfcLane.fromJson(_laneJson);

      final updated = AfcLane.partialUpdate(old, {'prep': false, 'load': false});

      expect(updated.isEmpty, isTrue);
    });
  });
}
