/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobileraker_pro/gcode_preview/data/model/gcode_moves.dart';
import 'package:mobileraker_pro/gcode_preview/data/model/gcode_structure.dart';
import 'package:mobileraker_pro/gcode_preview/gcode_parser.dart';

// Covers the G-code parser of the mobileraker_pro package this app is built with.
void main() {
  GCodeStructure parse(String gcode, {int chunkSize = 1 << 20}) {
    final bytes = utf8.encode(gcode);
    final parser = GCodeParser();
    for (var i = 0; i < bytes.length; i += chunkSize) {
      parser.add(bytes.sublist(i, (i + chunkSize).clamp(0, bytes.length)));
    }
    return parser.finish();
  }

  /// The moves as `type x y`.
  List<String> moves(GCodeStructure structure) => [
    for (var i = 0; i < structure.moves.length; i++)
      '${structure.moves.typeOf(i).name} ${structure.moves.x[i].toStringAsFixed(1)} ${structure.moves.y[i].toStringAsFixed(1)}',
  ];

  group('moves', () {
    test('a move with extrusion prints, one without travels', () {
      final structure = parse('G1 X10 Y0 E1\nG1 X10 Y10\nG0 X0 Y10 F9000\n');

      expect(moves(structure), ['extrude 10.0 0.0', 'travel 10.0 10.0', 'travel 0.0 10.0']);
    });

    test('a parameter that is not given keeps its value', () {
      final structure = parse('G1 X10 Y5\nG1 Y20\nG1 X30\n');

      expect(moves(structure), ['travel 10.0 5.0', 'travel 10.0 20.0', 'travel 30.0 20.0']);
    });

    test('relative positioning adds to the position', () {
      final structure = parse('G1 X10 Y10\nG91\nG1 X5 Y-2.5\nG90\nG1 X1 Y1\n');

      expect(moves(structure), ['travel 10.0 10.0', 'travel 15.0 7.5', 'travel 1.0 1.0']);
    });

    test('absolute extrusion extrudes the difference to the last value', () {
      final structure = parse('M82\nG1 X10 E5\nG1 X20 E5\nG1 X30 E4\nG92 E0\nG1 X40 E1\n');

      expect(moves(structure).map((m) => m.split(' ').first), ['extrude', 'travel', 'travel', 'extrude']);
    });

    test('relative extrusion extrudes its value, G91 does not switch the extruder', () {
      final structure = parse('M83\nG1 X10 E1\nG1 X20 E1\nG1 X30 E-1\nG91\nG90\nG1 X40 E1\n');

      expect(moves(structure).map((m) => m.split(' ').first), ['extrude', 'extrude', 'travel', 'extrude']);
    });

    test('filament that moves on the spot is a retraction or its undoing', () {
      final structure = parse('G1 X10 Y10\nG1 E-2 F2400\nG1 Z0.6\nG1 E2\nG10\nG11\n');

      expect(moves(structure), [
        'travel 10.0 10.0',
        'retract 10.0 10.0',
        'unretract 10.0 10.0',
        'retract 10.0 10.0',
        'unretract 10.0 10.0',
      ]);
    });

    test('comments, blank lines, lower case and missing spaces are read', () {
      final structure = parse('; G1 X99 Y99 E1\n\n  g1 x10 y10 e1 ; to the corner\nG1X20Y20E2\r\nG01 X30 Y30\n');

      expect(moves(structure), ['extrude 10.0 10.0', 'extrude 20.0 20.0', 'travel 30.0 30.0']);
    });

    test('other commands and macros move nothing', () {
      final structure = parse(
        'M104 S210\nG4 P500\nG38.2 X50\nSET_PRESSURE_ADVANCE ADVANCE=0.04\nGANTRY_LEVEL\nM204 S5000\nT1\nG1 X10 Y10\n',
      );

      expect(moves(structure), ['travel 10.0 10.0']);
    });

    test('homing and G92 set the position without a move', () {
      final structure = parse('G1 X50 Y50\nG28 X\nG91\nG1 X5 Y5\nG90\nG92 X100 Y100\nG91\nG1 X1 Y1\n');

      expect(moves(structure), ['travel 50.0 50.0', 'travel 5.0 55.0', 'travel 101.0 101.0']);
    });

    test('an arc is drawn as short lines around its center', () {
      // A quarter circle with radius 10 around 0/0, counter clockwise from 10/0 to 0/10
      final structure = parse('G1 X10 Y0\nG3 X0 Y10 I-10 J0 E1\n');
      final m = structure.moves;

      expect(m.length, greaterThan(10));
      expect(m.typeOf(m.length - 1), GCodeMoveType.extrude);
      expect(m.x.last, closeTo(0, 0.001));
      expect(m.y.last, closeTo(10, 0.001));
      for (var i = 1; i < m.length; i++) {
        expect(m.x[i] * m.x[i] + m.y[i] * m.y[i], closeTo(100, 0.01), reason: 'move $i is on the circle');
        expect(m.x[i], greaterThanOrEqualTo(-0.001));
        expect(m.y[i], greaterThanOrEqualTo(-0.001));
      }
    });

    test('a clockwise arc goes the other way round', () {
      // Three quarters of the circle from 10/0 to 0/10
      final structure = parse('G1 X10 Y0\nG2 X0 Y10 I-10 J0\n');

      expect(structure.moves.y.any((y) => y < -9), isTrue, reason: 'passes the bottom of the circle');
    });

    test('an arc without a center is a straight line', () {
      expect(moves(parse('G1 X10 Y0\nG2 X0 Y10 R10\n')), ['travel 10.0 0.0', 'travel 0.0 10.0']);
    });
  });

  group('file positions', () {
    test('a move knows the byte its line starts at, whatever the line endings and characters', () {
      const gcode = '; ä comment\r\nG1 X10 Y10\r\n\nG1 X20 Y20\n';
      final structure = parse(gcode);
      final bytes = utf8.encode(gcode);

      expect(structure.moves.filePositions, [
        utf8.encode('; ä comment\r\n').length,
        bytes.length - 'G1 X20 Y20\n'.length,
      ]);
    });

    test('a file read in small pieces gives the same result', () {
      const gcode = ';LAYER_CHANGE\nG1 Z0.2\nG1 X10 Y10 E1\n;LAYER_CHANGE\nG1 Z0.4\nG3 X0 Y20 I-10 J0 E2\nG1 X5 Y5';
      final whole = parse(gcode);

      for (final chunkSize in [1, 2, 3, 7, 16]) {
        final pieces = parse(gcode, chunkSize: chunkSize);
        expect(moves(pieces), moves(whole), reason: 'chunks of $chunkSize');
        expect(pieces.moves.filePositions, whole.moves.filePositions, reason: 'chunks of $chunkSize');
        expect(pieces.layers, whole.layers, reason: 'chunks of $chunkSize');
      }
    });

    test('the last line counts without a line break', () {
      expect(moves(parse('G1 X10 Y10\nG1 X20 Y20')), hasLength(2));
    });

    test('movesBefore counts the moves the printer has read', () {
      final structure = parse('G1 X1 Y1\nG1 X2 Y2\nG1 X3 Y3\n');
      final positions = structure.moves.filePositions;

      expect(structure.moves.movesBefore(0), 0);
      expect(structure.moves.movesBefore(positions[1]), 1);
      expect(structure.moves.movesBefore(positions[1] + 1), 2);
      expect(structure.moves.movesBefore(1 << 30), 3);
    });
  });

  group('layers', () {
    test('follow the comments of the slicer', () {
      for (final marker in [';LAYER_CHANGE', ';LAYER:1', '; CHANGE_LAYER', '; layer 2, Z = 0.4']) {
        final structure = parse(
          '$marker\nG1 Z0.2\nG1 X10 Y10 E1\nG1 X20 Y10 E2\n'
          '$marker\nG1 Z0.4\nG1 X10 Y10\nG1 X20 Y20 E3\n',
        );

        expect(structure.layers.map((l) => l.z), [closeTo(0.2, 1e-6), closeTo(0.4, 1e-6)], reason: marker);
        expect(structure.layers.map((l) => l.move), [0, 2], reason: marker);
        expect(structure.moveEndOf(0), 2);
        expect(structure.moveEndOf(1), 4);
      }
    });

    test('what is printed before the first layer of the slicer belongs to it', () {
      final structure = parse(
        'G1 Z0.3\nG1 X0 Y0\nG1 X100 Y0 E10 ; purge line\n'
        ';LAYER_CHANGE\nG1 Z0.2\nG1 X10 Y10 E11\n'
        ';LAYER_CHANGE\nG1 Z0.4\nG1 X20 Y20 E12\n',
      );

      expect(structure.layers.map((l) => l.move), [0, 3]);
      expect(structure.layers.first.z, closeTo(0.2, 1e-6), reason: 'the height it is printed at, not the purge line');
      expect(structure.layers.first.filePos, structure.moves.filePositions.first);
    });

    test('a layer of the slicer without moves is none', () {
      final structure = parse(';LAYER_CHANGE\n;LAYER_CHANGE\nG1 Z0.2\nG1 X10 Y10 E1\n;LAYER_CHANGE\n');

      expect(structure.layers, hasLength(1));
    });

    test('without comments a layer starts where printing goes on higher up', () {
      final structure = parse(
        'G1 Z5\nG1 X0 Y0\nG1 Z0.2\nG1 X10 Y0 E1\nG1 X10 Y10 E2\n'
        'G1 Z0.4\nG1 X0 Y10 E3\n'
        'G1 Z0.6\nG1 X5 Y5\nG1 X0 Y0 E4\n',
      );

      expect(structure.layers.map((l) => l.z), [closeTo(0.2, 1e-6), closeTo(0.4, 1e-6), closeTo(0.6, 1e-6)]);
      // The travel to the start of the third layer is still part of the second one
      expect(structure.layers.map((l) => l.move), [0, 3, 5]);
    });

    test('without comments a hop of the nozzle is no layer', () {
      final structure = parse(
        'G1 Z0.2\nG1 X10 Y0 E1\n'
        'G1 Z0.8\nG1 X50 Y50\nG1 Z0.2\nG1 X60 Y50 E2\n',
      );

      expect(structure.layers, hasLength(1));
    });

    test('without comments a vase is not a layer per move', () {
      final spiral = StringBuffer('G1 Z0.2\nG1 X0 Y0\n');
      for (var i = 1; i <= 400; i++) {
        spiral.writeln('G1 X${i % 2 == 0 ? 0 : 10} Y${i % 4 < 2 ? 0 : 10} Z${(0.2 + i * 0.002).toStringAsFixed(3)} E$i');
      }
      final structure = parse(spiral.toString());

      expect(structure.moves.length, 401);
      expect(structure.layers.length, inInclusiveRange(15, 25), reason: '0.8 mm in steps of at least 0.04 mm');
    });

    test('layerOfMove finds the layer of a move', () {
      final structure = parse(';LAYER:0\nG1 X1 Y1\nG1 X2 Y2\n;LAYER:1\nG1 X3 Y3\n;LAYER:2\nG1 X4 Y4\nG1 X5 Y5\n');

      expect([for (var move = 0; move < 5; move++) structure.layerOfMove(move)], [0, 0, 1, 2, 2]);
    });

    test('a file without moves has no layers', () {
      final structure = parse('; nothing\nM104 S0\n');

      expect(structure.layers, isEmpty);
      expect(structure.moves.length, 0);
      expect(structure.maxLayer, 0);
    });
  });

  group('parseGCodeFile', () {
    test('reads a file in the background and reports its progress', () async {
      final dir = await Directory.systemTemp.createTemp('gcode_parser_test');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/cube.gcode');
      final gcode = StringBuffer();
      for (var layer = 0; layer < 50; layer++) {
        gcode.writeln(';LAYER_CHANGE\nG1 Z${(0.2 * (layer + 1)).toStringAsFixed(1)}');
        for (var i = 0; i < 200; i++) {
          gcode.writeln('G1 X${i % 20} Y${i % 7} E${layer * 200 + i}');
        }
      }
      await file.writeAsString(gcode.toString());

      final progress = <double>[];
      final structure = await parseGCodeFile(file.path, onProgress: progress.add);

      expect(structure.layers, hasLength(50));
      expect(structure.moves.length, 50 * 200);
      expect(progress, isNotEmpty);
      expect(progress, orderedEquals([...progress]..sort()), reason: 'only goes up');
      expect(progress.last, lessThanOrEqualTo(1));
    });

    test('fails for a file that is not there', () async {
      await expectLater(parseGCodeFile('/nowhere/missing.gcode'), throwsFormatException);
    });
  });
}
