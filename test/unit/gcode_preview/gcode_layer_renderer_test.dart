/*
 * Copyright (c) 2026. Patrick Schmidt.
 * All rights reserved.
 */

import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobileraker_pro/gcode_preview/data/model/gcode_structure.dart';
import 'package:mobileraker_pro/gcode_preview/gcode_layer_renderer.dart';
import 'package:mobileraker_pro/gcode_preview/gcode_parser.dart';

// Covers the G-code layer renderer of the mobileraker_pro package this app is built with.
void main() {
  GCodeStructure parse(String gcode) => (GCodeParser()..add(utf8.encode(gcode))).finish();

  double lengthOf(Path path) => path.computeMetrics().fold(0, (sum, metric) => sum + metric.length);

  // Two layers: a 10 mm square, then a travel and a 20 mm line with a retraction before it
  final structure = parse(
    ';LAYER_CHANGE\nG1 Z0.2\nG1 X0 Y0\nG1 X10 Y0 E1\nG1 X10 Y10 E2\nG1 X0 Y10 E3\nG1 X0 Y0 E4\n'
    ';LAYER_CHANGE\nG1 E3 F2400\nG1 Z0.4\nG1 X50 Y50\nG1 E4\nG1 X70 Y50 E5\n',
  );
  final renderer = GCodeLayerRenderer(structure);

  test('a layer is its printed lines, its travels and its retractions', () {
    final first = renderer.createRenderDataForLayer(layerIndex: 0);
    expect(lengthOf(first.extrusion), closeTo(40, 0.01));
    expect(first.extrusion.getBounds(), const Rect.fromLTRB(0, 0, 10, 10));
    expect(lengthOf(first.travel), 0, reason: 'the first move of a file has no start');
    expect(first.z, closeTo(0.2, 1e-6));

    final second = renderer.createRenderDataForLayer(layerIndex: 1);
    expect(lengthOf(second.extrusion), closeTo(20, 0.01));
    expect(lengthOf(second.travel), closeTo(70.71, 0.01), reason: 'from 0/0 to 50/50');
    expect(second.retractions, [0, 0]);
    expect(second.unretractions, [50, 50]);
    expect(second.z, closeTo(0.4, 1e-6));
  });

  test('the meta data names the moves and file positions of the layer', () {
    final first = renderer.createRenderDataForLayer(layerIndex: 0).metaData;
    final second = renderer.createRenderDataForLayer(layerIndex: 1).metaData;

    expect((first.layer, first.maxLayer, first.moveStart, first.moveEnd, first.currentMove), (0, 2, 0, 5, 5));
    expect((second.layer, second.moveStart, second.moveEnd, second.currentMove), (1, 5, 9, 9));
    expect(first.filePosStart, structure.moves.filePositions.first);
    expect(first.filePosEnd, second.filePosStart);
    expect(second.filePosEnd, structure.moves.filePositions.last);
  });

  test('stopping at a move draws the moves before it and puts the toolhead there', () {
    final data = renderer.createRenderDataForLayer(layerIndex: 0, stopAtMove: 3);

    expect(lengthOf(data.extrusion), closeTo(20, 0.01));
    expect(data.metaData.currentMove, 3);
    expect(data.toolhead, const Offset(10, 10));
  });

  test('stopping before the first move of a layer draws nothing of it', () {
    final data = renderer.createRenderDataForLayer(layerIndex: 1, stopAtMove: 5);

    expect(lengthOf(data.extrusion), 0);
    expect(data.retractions, isEmpty);
    expect(data.toolhead, isNull);
  });

  test('a move outside the layer is clamped to it', () {
    expect(renderer.createRenderDataForLayer(layerIndex: 1, stopAtMove: 2).metaData.currentMove, 5);
    expect(renderer.createRenderDataForLayer(layerIndex: 0, stopAtMove: 99).metaData.currentMove, 5);
    expect(renderer.createRenderDataForLayer(layerIndex: 99).metaData.layer, 1);
    expect(renderer.createRenderDataForLayer(layerIndex: -1).metaData.layer, 0);
  });

  test('stopping at a file position draws what the printer has read', () {
    final thirdMove = structure.moves.filePositions[2];

    final data = renderer.createRenderDataForLayer(layerIndex: 0, stopAtFilePos: thirdMove);

    expect(data.metaData.currentMove, 2);
    expect(lengthOf(data.extrusion), closeTo(10, 0.01));
  });

  test('a file position selects its layer', () {
    final positions = structure.moves.filePositions;

    expect(renderer.createRenderDataForFilePosition(0).metaData.layer, 0);
    expect(renderer.createRenderDataForFilePosition(0).metaData.currentMove, 0);
    // The printer is reading the 4th move: 3 are done
    final inFirst = renderer.createRenderDataForFilePosition(positions[3]);
    expect((inFirst.metaData.layer, inFirst.metaData.currentMove), (0, 3));
    // The first move of the second layer was read
    final inSecond = renderer.createRenderDataForFilePosition(positions[5] + 1);
    expect((inSecond.metaData.layer, inSecond.metaData.currentMove), (1, 6));
    // The end of the file
    final done = renderer.createRenderDataForFilePosition(1 << 30);
    expect((done.metaData.layer, done.metaData.currentMove), (1, 9));
  });

  test('comes with the layers below and above, unless they are not wanted', () {
    final first = renderer.createRenderDataForLayer(layerIndex: 0);
    expect(first.previousLayer, isNull);
    expect(lengthOf(first.nextLayer!), closeTo(20, 0.01));

    final second = renderer.createRenderDataForLayer(layerIndex: 1);
    expect(lengthOf(second.previousLayer!), closeTo(40, 0.01));
    expect(second.nextLayer, isNull);

    final alone = renderer.createRenderDataForLayer(layerIndex: 1, lastNext: false);
    expect(alone.previousLayer, isNull);
  });

  test('a file without layers renders as nothing', () {
    final empty = GCodeLayerRenderer(GCodeStructure.empty());

    final data = empty.createRenderDataForLayer(layerIndex: 0);
    expect((data.metaData.maxLayer, data.metaData.moveStart, data.metaData.moveEnd), (0, 0, 0));
    expect(empty.createRenderDataForFilePosition(500).metaData.currentMove, 0);
  });
}
